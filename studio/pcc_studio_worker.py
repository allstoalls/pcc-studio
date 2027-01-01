"""The shared PCC script runner and persistent console for local Studio processes."""

import json
import sys

from pcc_studio_session import StudioSession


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


def run_worker():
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
    return None
