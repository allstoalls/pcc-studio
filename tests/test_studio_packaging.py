from pathlib import Path
import subprocess
import sys


def test_package_help():
    tool = Path(__file__).resolve().parents[1] / "tools/package_studio.py"
    result = subprocess.run([sys.executable, tool, "--help"], capture_output=True, text=True, timeout=15)
    assert result.returncode == 0, result.stderr
    assert "--program" in result.stdout
    assert "--engine" in result.stdout
    assert "--document-type" in result.stdout and "--url-scheme" in result.stdout
