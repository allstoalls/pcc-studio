"""An editor run owns its globals. The console owns one namespace until reset.

The app executes trusted local programs. A session is not a security sandbox.
Only the serial engine worker may redirect this process's Python streams.
"""

import sys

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


def variables(frame):
    """Display scalar values without invoking arbitrary user repr methods."""
    rows = []
    for key, value in frame.f_locals.items():
        if isinstance(key, str) and not key.startswith("__"):
            kind = type(value)
            label = "<" + kind.__name__ + ">"
            if kind is str:
                label = repr(value[:120])
            elif kind is bool or kind is float or value is None:
                label = repr(value)
            elif kind is int and -10**50 < value < 10**50:
                label = str(value)
            rows.append(key[:60] + " = " + label)
            if len(rows) == 60:
                break
    return "\n".join(rows)


class StudioSession:
    def __init__(self, surface):
        self.app = AppSession(surface)
        self.output = self.app.signal("")
        self.status = self.app.signal("Ready")
        self.console = {"__name__": "__console__"}
        self.running = False

    def reset(self):
        self.app.check_open()
        if self.running:
            raise RuntimeError("cannot reset a running session")
        self.console = {"__name__": "__console__"}
        self.app.dispatch(self.publish, "Ready", "")

    def publish(self, status, output):
        self.status.value = status
        self.output.value = output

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
        self.app.close()
