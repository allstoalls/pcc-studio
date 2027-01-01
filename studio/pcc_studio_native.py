"""PCC entry point for the standalone application and its worker processes."""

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
import bisect
import queue
import signal
import struct
import tokenize

from pcc_studio_worker import run_worker


def main():
    result = run_worker()
    if result is not None:
        return result
    base = os.path.dirname(os.path.abspath(sys.executable))
    if sys.platform == "darwin":
        base = os.path.join(os.path.dirname(base), "Resources")
    modules = os.path.join(base, "studio")
    sys.path.insert(0, modules)
    importlib.invalidate_caches()
    desktop = importlib.import_module("studio_desktop")
    return desktop.main(base, sys.argv[1:])


if __name__ == "__main__":
    sys.exit(main())
