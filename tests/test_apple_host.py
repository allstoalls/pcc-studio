from pathlib import Path
import shutil
import subprocess
import sys

import pytest


@pytest.mark.skipif(sys.platform != "darwin" or not shutil.which("xcrun"), reason="requires Xcode")
def test_request_ownership_reset_and_cancellation(tmp_path):
    root = Path(__file__).resolve().parents[1]
    binary = tmp_path / "bridge"
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", root / "apple/StudioBridge.swift",
                    root / "tests/bridge.swift", "-o", binary], check=True, timeout=60)
    subprocess.run([binary], check=True, timeout=15)


@pytest.mark.skipif(sys.platform != "darwin" or not shutil.which("xcrun"), reason="requires Xcode")
def test_project_references_rename_and_conflicting_edits(tmp_path):
    root = Path(__file__).resolve().parents[1]
    binary = tmp_path / "index"
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", root / "apple/ProjectIndex.swift",
                    root / "tests/ProjectCheck.swift", "-o", binary], check=True, timeout=60)
    subprocess.run([binary], check=True, timeout=15)
