"""PCC application entry point. Apple owns the main loop, PCC owns the engine.

Use this file as a compiler entry with pcc-gui's module directory on PCC_PACKAGE_SITE.
The dynamic library is bundled with the app and contains only the UI host.
"""

# Dynamically entered programs have no static import graph of their own.
# Link the standard library providers into the executable so the ordinary
# importer can find them even in an empty workspace.
import abc
import argparse
import array
import ast
import atexit
import base64
import calendar
import collections.abc
import contextlib
import contextvars
import ctypes
import dataclasses
import datetime
import decimal
import difflib
import fractions
import functools
import gc
import gzip
import hashlib
import importlib.machinery
import importlib.resources
import importlib.util
import inspect
import itertools
import json
import locale
import logging
import math
import numbers
import operator
import os
import pathlib
import platform
import pprint
import re
import secrets
import shlex
import shutil
import subprocess
import sys
import tempfile
import textwrap
import threading
import time
import traceback
import types
import urllib.parse
import uuid
import warnings
import weakref

import pcc_gui_kit
from pcc_studio_session import StudioSession, debug_snapshot
from pcc.extern import c_abi_typed_export, c_int32, c_int64, c_obj, c_ptr, c_rawptr, extern
from pcc.unsafe import (
    call_i32_ptr1, call_void_ptr1, cstr, dynamic_library_open,
    dynamic_library_symbol, function_addr, int_to_ptr, load_i64, load_ptr, null,
    ptr_add, ptr_is_null, ptr_to_int, stack_alloc, store_i64, store_ptr,
)


create = extern("pcc_kit_surface_create", (c_int64,), c_int64)
visit = extern("pcc_kit_surface_run", (c_int64, c_ptr, c_ptr), c_int32)
destroy = extern("pcc_kit_surface_destroy", (c_int64,), c_int32)
commit = extern("pcc_kit_surface_commit", (c_int64, c_ptr, c_int64), c_int64)
node = extern("pcc_kit_create", (c_int64,), c_int64)
copy_text = extern("pcc_kit_text_copy", (c_int64, c_int64, c_int64, c_ptr, c_int64, c_int64, c_int32), c_int32)
new_text = extern("py_str_new", (c_rawptr, c_int64), c_obj)
utf8 = extern("py_str_utf8", (c_obj,), c_rawptr)
byte_count = extern("py_str_byte_len", (c_obj,), c_int64)
library_call = extern("pcc_library_call", (
    c_int64, c_int64, c_int64, c_int64, c_int64, c_int64, c_int64, c_int64, c_int64,
), c_int64)


def blocking_host_call(address: int) -> int:
    # The UI loop and the request wait may block indefinitely. The runtime
    # parks the caller with a stack anchor so another thread can collect.
    return library_call(address, 0, 0, 0, 0, 0, 0, 0, 0)


@c_abi_typed_export("studio_commit", "i32", ("ptr",))
def studio_commit(state: c_ptr) -> int:
    root = load_i64(state, 0)
    if root == -1:
        root = node(-1)
        if root < 0:
            return -1
        store_i64(state, 0, root)
    if copy_text(root, 0, 0, load_ptr(state, 8), load_i64(state, 16), 14, 0x00304050) != 0:
        return -2
    request = load_ptr(state, 24)
    used = commit(root, ptr_add(request, 48), load_i64(request, 24))
    store_i64(request, 32, used)
    if used < 0:
        return -3
    return 0


def serve(address: int):
    library = int_to_ptr(address)
    receive = dynamic_library_symbol(library, cstr("studio_receive"))
    finish = dynamic_library_symbol(library, cstr("studio_finish"))
    stop = dynamic_library_symbol(library, cstr("studio_cancelled"))
    trace = dynamic_library_symbol(library, cstr("studio_debug"))
    if ptr_is_null(receive) or ptr_is_null(finish) or ptr_is_null(stop):
        raise RuntimeError("incomplete Studio host ABI")
    surface = create(8)
    if surface <= 0:
        raise RuntimeError("cannot allocate a Studio surface")
    state = stack_alloc(32)
    store_i64(state, 0, -1)
    session = StudioSession(surface)

    def cancelled():
        return call_i32_ptr1(stop, null()) != 0

    def pause(frame):
        if ptr_is_null(trace):
            raise RuntimeError("debugger unavailable")
        line = frame.f_lineno
        # Query before formatting a snapshot. Only suspended lines need one.
        step = library_call(ptr_to_int(trace), line, 0, -1, 0, 0, 0, 0, 0)
        if step <= 0:
            return step < 0
        snapshot = debug_snapshot(frame)
        size = byte_count(snapshot)
        address = utf8(snapshot)
        return library_call(ptr_to_int(trace), line, address, size, 0, 0, 0, 0, 0) < 0

    try:
        while True:
            request = int_to_ptr(blocking_host_call(ptr_to_int(receive)))
            if ptr_is_null(request):
                break
            try:
                mode = load_i64(request, 16)
                if mode == 2:
                    session.reset()
                else:
                    source = new_text(load_ptr(request, 0), load_i64(request, 8))
                    if mode >= 16:
                        payload = json.loads(source)
                        session.run_project(payload["source"], payload["paths"], mode == 17,
                                            cancelled, pause if mode == 19 else None)
                    elif mode == 4:
                        session.check(source)
                    elif mode == 5:
                        session.publish("Ready", sys.platform + "\n" + "\n".join(sorted(
                            name for name in sys.modules if not name.startswith("_")
                            and not name.startswith("pcc_") and "." not in name)))
                    elif mode == 3:
                        session.run(source, False, cancelled, pause)
                    else:
                        session.run(source, mode == 1, cancelled)
                status = session.status.value
                output = session.output.value
                code = 0
                if status == "Error":
                    code = 1
                if status == "Stopped":
                    code = 2
                store_i64(request, 40, code)
                store_ptr(state, 8, utf8(output))
                store_i64(state, 16, byte_count(output))
                store_ptr(state, 24, request)
                if visit(surface, function_addr("studio_commit"), state) != 0:
                    store_i64(request, 40, 3)
            finally:
                call_void_ptr1(finish, request)
    finally:
        session.close()
        destroy(surface)


def open_host():
    if sys.platform == "ios":
        return dynamic_library_open(cstr("@executable_path/Frameworks/PCCStudio.framework/PCCStudio"))
    return dynamic_library_open(cstr("@executable_path/../Frameworks/PCCStudio.framework/PCCStudio"))


def serve_console(paths):
    """Run a serial PCC console in its own process until the window closes."""
    session = StudioSession(0)
    reader, writer = sys.stdin, sys.stdout
    try:
        while True:
            request = reader.readline()
            if not request:
                return 0
            source = json.loads(request)
            session.run_project(source, paths, interactive=True)
            reply = {"text": session.output.value, "status": 0 if session.status.value == "Finished" else 1}
            writer.write(json.dumps(reply) + "\n")
            writer.flush()
    finally:
        session.close()


def main():
    if len(sys.argv) >= 2 and sys.argv[1] == "--studio-console":
        return serve_console(sys.argv[2:])
    if len(sys.argv) > 2 and sys.argv[1] in ("--run", "--studio-file"):
        source = sys.argv[2]
        if sys.argv[1] == "--studio-file":
            with open(source, "r", encoding="utf-8") as stream:
                source = stream.read()
        session = StudioSession(0)
        if sys.argv[1] == "--studio-file":
            session.run_project(source, sys.argv[3:], cancelled=lambda: False)
        else:
            session.run(source, cancelled=lambda: False)
        print(session.output.value, end="")
        ok = session.status.value == "Finished"
        session.close()
        return 0 if ok else 1
    library = open_host()
    if ptr_is_null(library):
        print("Unable to open the bundled PCCStudio framework", file=sys.stderr)
        return 2
    start = dynamic_library_symbol(library, cstr("studio_start"))
    if ptr_is_null(start):
        return 3
    engine = threading.Thread(target=serve, args=(ptr_to_int(library),), daemon=True)
    engine.start()
    return blocking_host_call(ptr_to_int(start))


if __name__ == "__main__":
    sys.exit(main())
