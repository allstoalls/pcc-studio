"""Host references for Studio's serial Python and composition sessions."""

import os
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
GUI = Path(os.environ.get("PCC_GUI_ROOT", ROOT.parent / "pcc-gui"))
sys.path[:0] = [str(ROOT / "studio"), str(GUI / "pcc_gui")]
try:
    from pcc_studio_session import Output, StudioSession, variables
finally:
    del sys.path[:2]


def test_console_identity_errors_reset_and_script_isolation():
    a, b = StudioSession(1), StudioSession(2)
    observed = []
    a.app.effect(lambda: observed.append((a.status.value, a.output.value)))
    previous = sys.stdout, sys.stderr, sys.gettrace()
    a.run("x = []; y = x", True)
    assert a.run("x is y", True) == "Finished"
    assert observed[-1] == ("Finished", "True\n")
    assert b.run("x", True) == "Error"
    assert a.run("print(x)") == "Error"
    assert "NameError" in a.output.value
    assert a.run('print("你好"); raise ValueError("bad")') == "Error"
    assert a.output.value == "你好\nValueError: bad\n"
    assert a.run("raise SystemExit(2)") == "Error"
    assert a.run("x is y", True) == "Finished"
    assert a.output.value == "True\n"
    a.reset()
    assert a.run("x", True) == "Error"
    assert previous == (sys.stdout, sys.stderr, sys.gettrace())
    a.close()
    b.close()


def test_cancellation_restores_trace_and_worker_can_run_again():
    app = StudioSession(1)
    previous = sys.gettrace()
    calls = []

    def cancelled():
        calls.append(1)
        return len(calls) > 10

    assert app.run("for i in range(500):\n    pass", False, cancelled) == "Stopped"
    assert previous is sys.gettrace()
    assert app.run("print(6 * 7)") == "Finished"
    assert app.output.value == "42\n"
    app.close()


def test_bounded_output_preserves_utf8_and_empty_writes():
    output = Output()
    assert output.write("") == 0
    assert output.write("🌎" * 32768) == 32768
    assert not output.clipped
    assert output.write("a") == 1
    assert output.read() == "🌎" * 32768 + "\n[Output limit reached]"


def test_debugger_sees_live_frames_and_exception_location():
    session = StudioSession(4)
    snapshots = []

    def pause(frame):
        snapshots.append((frame.f_lineno, variables(frame)))
        return False

    assert session.run("a = 14\nb = 3\nprint(a * b)", debugger=pause) == "Finished"
    assert [line for line, _ in snapshots] == [1, 2, 3]
    assert snapshots[1][1] == "a = 14"
    assert session.output.value == "42\n"
    assert session.run("x = 1\nraise ValueError(x)", cancelled=lambda: False) == "Error"
    assert 'File "main.py", line 2' in session.output.value
    session.close()
