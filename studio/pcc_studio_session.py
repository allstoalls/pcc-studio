"""An editor run owns its globals. The console owns one namespace until reset.

The app executes trusted local programs. A session is not a security sandbox.
Only the serial engine worker may redirect this process's Python streams.
"""

import importlib
import sys
# This is the evaluator's dependency on typing as a runtime module. Code
# entered at the prompt can inspect any of its names, including NamedTuple.
import typing

from pcc_gui_session import AppSession


class Output:
    def __init__(self):
        self.parts = []
        self.remaining = 32768
        self.clipped = False

    def write(self, text):
        if not isinstance(text, str):
            raise TypeError("expected text")
        length = len(text)
        if length > self.remaining:
            self.clipped = True
        if length and self.remaining:
            chunk = text[:self.remaining]
            self.parts.append(chunk)
            self.remaining -= len(chunk)
        return length

    def flush(self):
        pass

    def read(self):
        return "".join(self.parts) + ("\n[Output limit reached]" if self.clipped else "")


class Stopped(BaseException):
    pass


def _value(value, depth):
    kind = type(value)
    if kind is str:
        return repr(value[:120])
    if kind is bool or kind is float or value is None:
        return repr(value)
    if kind is int and -10**50 < value < 10**50:
        return str(value)
    if depth and (kind is list or kind is tuple or kind is dict):
        parts = []
        for element in value.items() if kind is dict else value:
            if len(parts) == 6:
                parts.append("…")
                break
            if kind is dict:
                item = _value(element[0], 0) + ": " + _value(element[1], 0)
            else:
                item = _value(element, 0)
            parts.append(item)
        return kind.__name__ + "(" + str(len(value)) + ") [" + ", ".join(parts)[:320] + "]"
    return "<" + kind.__name__ + ">"


def variables(frame):
    """Display scalar values without invoking arbitrary user repr methods."""
    rows = []
    for key, value in frame.f_locals.items():
        if isinstance(key, str) and not key.startswith("__"):
            label = _value(value, 1)
            rows.append(key[:60] + " = " + label)
            if len(rows) == 60:
                break
    return "\n".join(rows)


def debug_snapshot(frame):
    """Bounded snapshots. Never keep live debugger frames across a host wait."""
    lines = [variables(frame)]
    for _ in range(24):
        if frame is None or frame.f_code.co_filename != "main.py":
            break
        name = getattr(frame.f_code, "co_name", "<module>")
        lines.append("↳ " + name[:120] + " · " + str(frame.f_lineno))
        frame = getattr(frame, "f_back", None)
    return "\n".join(lines)


class StudioSession:
    def __init__(self, surface):
        self.app = AppSession(surface)
        self.output = self.app.signal("")
        self.status = self.app.signal("Ready")
        self.console = {"__name__": "__console__"}
        # A project can contain the sources of the interpreter itself.
        # A matching path does not make a startup module disposable.
        self.startup = dict(sys.modules)
        self.modules = {}
        self.module_paths = []
        self.running = False

    def reset(self):
        self.app.check_open()
        if self.running:
            raise RuntimeError("cannot reset a running session")
        self.console = {"__name__": "__console__"}
        self.modules.clear()
        self.module_paths = []
        self.app.dispatch(self.publish, "Ready", "")

    def publish(self, status, output):
        self.status.value = status
        self.output.value = output

    def check(self, source):
        self.app.check_open()
        if self.running:
            raise RuntimeError("cannot check a running session")
        try:
            compile(source, "main.py", "exec")
        except SyntaxError as error:
            line = getattr(error, "lineno", None) or 1
            self.app.dispatch(self.publish, "Error", str(line) + "\n" + str(error)[:300])
        else:
            self.app.dispatch(self.publish, "Ready", "")

    def run_project(self, source, paths, interactive=False, cancelled=None, debugger=None):
        """Use PCC's source importer. Keep the console's imported objects until reset."""
        if interactive and paths != self.module_paths:
            self.reset()
            self.module_paths = list(paths)
        old_path = sys.path
        old_bytecode = sys.dont_write_bytecode
        saved = {}
        try:
            sys.dont_write_bytecode = True
            sys.path = list(paths)
            for name, module in list(sys.modules.items()):
                if self.startup.get(name) is module:
                    continue
                filename = getattr(module, "__file__", None)
                if isinstance(filename, str) and any(filename.startswith(p + "/") for p in paths):
                    saved[name] = module
                    del sys.modules[name]
            if interactive:
                sys.modules.update(self.modules)
            importlib.invalidate_caches()
            return self.run(source, interactive, cancelled, debugger)
        finally:
            for name, module in list(sys.modules.items()):
                if self.startup.get(name) is module:
                    continue
                filename = getattr(module, "__file__", None)
                if isinstance(filename, str) and any(filename.startswith(p + "/") for p in paths):
                    if interactive:
                        self.modules[name] = module
                    del sys.modules[name]
            sys.modules.update(saved)
            sys.path = old_path
            sys.dont_write_bytecode = old_bytecode

    def run(self, source, interactive=False, cancelled=None, debugger=None):
        self.app.check_open()
        if self.running:
            raise RuntimeError("execution is already in progress")
        namespace = self.console if interactive else {"__name__": "__main__", "__file__": "main.py"}
        stream = Output()
        previous_out = sys.stdout
        previous_err = sys.stderr
        previous_trace = sys.gettrace()
        self.location = 0

        def trace(frame, event, arg):
            if cancelled is not None and cancelled():
                raise Stopped()
            if event == "line" and frame.f_code.co_filename == "main.py":
                self.location = frame.f_lineno
                if debugger is not None and debugger(frame):
                    raise Stopped()
            return trace

        self.running = True
        status = "Finished"
        try:
            sys.stdout = stream
            sys.stderr = stream
            if cancelled is not None or debugger is not None:
                if cancelled is not None and cancelled():
                    raise Stopped()
                sys.settrace(trace)
            if interactive:
                try:
                    code = compile(source, "<console>", "eval")
                except SyntaxError:
                    exec(compile(source, "<console>", "exec"), namespace)
                else:
                    result = eval(code, namespace)
                    if result is not None:
                        namespace["_"] = result
                        stream.write(repr(result) + "\n")
            else:
                exec(compile(source, "main.py", "exec"), namespace)
        except Stopped:
            status = "Stopped"
        except BaseException as error:
            status = "Error"
            if not interactive:
                line = getattr(error, "lineno", 0) or self.location
                if line:
                    stream.write('File "main.py", line ' + str(line) + "\n")
            stream.write(type(error).__name__ + ": " + str(error) + "\n")
        finally:
            sys.settrace(previous_trace)
            sys.stdout = previous_out
            sys.stderr = previous_err
            self.running = False
        self.app.dispatch(self.publish, status, stream.read())
        return status

    def close(self):
        if self.running:
            raise RuntimeError("stop the worker before closing the session")
        self.console.clear()
        self.modules.clear()
        self.startup.clear()
        self.app.close()
