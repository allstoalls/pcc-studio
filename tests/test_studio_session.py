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


def test_local_imports_are_fresh_for_runs_and_stable_in_the_console(tmp_path):
    source = tmp_path / "project_helpers.py"
    source.write_text("values = [21]\n")
    session = StudioSession(3)
    previous = sys.path
    paths = [str(tmp_path)]
    session.run_project("import project_helpers as x; x.values.append(42)", paths, True)
    session.run_project("import project_helpers as y; print(x is y, y.values)", paths, True)
    assert session.output.value == "True [21, 42]\n"
    session.run_project("import project_helpers as y; print(y.values)", paths)
    assert session.output.value == "[21]\n"
    session.reset()
    session.run_project("import project_helpers as y; print(y.values)", paths, True)
    assert session.output.value == "[21]\n"
    assert sys.path is previous and "project_helpers" not in sys.modules
    session.close()


def test_static_check_never_executes_and_debug_snapshot_bounds_user_values():
    from pcc_studio_session import debug_snapshot
    session = StudioSession(7)
    session.check("raise SystemExit(4)")
    assert session.status.value == "Ready" and not session.output.value
    session.check("value = 1\nif :")
    assert session.status.value == "Error" and session.output.value.startswith("2\n")
    frames = []
    source = "def double(n):\n    items = [1, 2, 3]\n    return n * 2\nprint(double(21))"
    session.run(source, debugger=lambda frame: frames.append(debug_snapshot(frame)))
    assert any("↳ double · 3" in frame and "↳ <module> · 4" in frame
               and "list(3) [1, 2, 3]" in frame for frame in frames)
    session.close()


def test_source_project_does_not_displace_modules_owning_its_interpreter():
    import pcc_studio_session as owner

    session = StudioSession(31)
    try:
        session.run_project("import pcc_studio_session as running; print(running.__name__)",
                            [str(Path(owner.__file__).parent)], True)
        assert session.output.value == "pcc_studio_session\n"
        assert session.console["running"] is owner
        assert sys.modules["pcc_studio_session"] is owner
        assert "pcc_studio_session" not in session.modules
    finally:
        session.close()
