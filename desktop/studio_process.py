"""Async script and persistent console workers, both running this executable."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import time

LIMIT = 1048576


class Process:
    def __init__(self, exe=None):
        self.engine = exe or sys.executable
        self.child = None
        self.folder = ""
        self.console_paths = None
        self.active = False
        self.result = ""
        self.start = 0.0
        self.figure = None
        self.inspector = False

    def close(self):
        self.active = False
        child = self.child
        self.child = None
        self.console_paths = None
        if child:
            if child.poll() is None:
                child.kill()
            if child.stdin:
                child.stdin.close()
            child.wait()
        if self.folder:
            shutil.rmtree(self.folder, ignore_errors=True)
            self.folder = ""

    def start_job(self, code, paths, console=False, seconds=60, inspect=False):
        if self.active:
            raise ValueError("A request is already running.")
        if len(code.encode()) > LIMIT:
            raise ValueError("The program exceeds 1 MiB.")
        if not console or not self.child or self.child.poll() is not None or self.console_paths != paths:
            self.close()
            self.folder = tempfile.mkdtemp(prefix="pcc-studio-")
            self.result = os.path.join(self.folder, "output")
            self.offset = 0
            self.figure = None
            self.inspector = inspect
            env = dict(os.environ)
            env["MPLBACKEND"] = "Agg"
            env["MPLCONFIGDIR"] = os.path.join(self.folder, "plot-config")
            if console:
                self.console_paths = list(paths)
                command = [self.engine, "--studio-console"] + list(paths)
            else:
                filename = os.path.join(self.folder, "main.py")
                with open(filename, "w", encoding="utf-8") as stream:
                    stream.write(code)
                command = [self.engine, "--studio-file", filename] + list(paths)
                if inspect:
                    compiler = env.get("PCC1") or shutil.which("pcc1") or os.path.expanduser("~/.local/bin/pcc1")
                    if not os.path.isfile(compiler):
                        self.close()
                        raise ValueError("Set PCC1 to the installed native compiler.")
                    command = [compiler, "--python-library", "--emit-llvm=module.ll", filename]
            try:
                with open(self.result, "wb") as output:
                    self.child = subprocess.Popen(command, env=env, cwd=self.folder, stdout=output,
                        stdin=subprocess.PIPE if console else subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL if console else subprocess.STDOUT)
            except Exception:
                self.close()
                raise
        if console:
            try:
                self.child.stdin.write((json.dumps(code, ensure_ascii=False) + "\n").encode())
                self.child.stdin.flush()
            except Exception:
                self.close()
                raise
        self.start = time.monotonic()
        self.deadline = self.start + seconds
        self.active = True

    def poll(self):
        if not self.active:
            return None
        exit_code = self.child.poll()
        console = self.console_paths is not None
        if exit_code is None and time.monotonic() >= self.deadline:
            self.close()
            return 2, "Time limit reached. Process stopped.\n"
        if not console and exit_code is None:
            return None
        target = self.result
        if self.inspector and exit_code == 0:
            target = os.path.join(self.folder, "module.ll")
        with open(target, "rb") as stream:
            if self.offset:
                stream.seek(self.offset)
            data = stream.read(LIMIT + 1)
        if console:
            if not data.endswith(b"\n") and exit_code is None and len(data) <= LIMIT:
                return None
            self.active = False
            if exit_code is not None:
                self.close()
                return 1, "PCC console exited with status " + str(exit_code) + ". Variables were reset.\n"
            try:
                self.offset += len(data)
                value = json.loads(data.decode("utf-8"))
                return value["status"], value["text"]
            except Exception:
                self.close()
                return 1, "Invalid console response. Variables were reset.\n"
        self.active = False
        text = data[:LIMIT].decode("utf-8", "replace")
        if len(data) > LIMIT:
            text += "\n[Output limit reached]"
        if exit_code:
            if not text or exit_code < 0:
                text += "PCC worker exited with status " + str(exit_code) + ".\n"
            return 1, text
        image = os.path.join(self.folder, "figure.png")
        if os.path.isfile(image) and not os.path.islink(image) and os.path.getsize(image) <= 16777216:
            with open(image, "rb") as stream:
                header = stream.read(24)
            if header[:8] == b"\x89PNG\r\n\x1a\n" and len(header) == 24:
                w = int.from_bytes(header[16:20], "big")
                h = int.from_bytes(header[20:24], "big")
                if 0 < w <= 8192 and 0 < h <= 8192 and w * h <= 24000000:
                    self.figure = image
        return 0, text
