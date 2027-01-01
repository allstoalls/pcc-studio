from pathlib import Path
import os
import shutil
import subprocess
import sys

import pytest


@pytest.mark.skipif(sys.platform != "darwin" or not shutil.which("xcrun"), reason="requires Swift")
def test_python_project_navigation(tmp_path):
    root = Path(__file__).resolve().parents[1]
    binary = tmp_path / "navigate"
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", root / "apple/ProjectNavigation.swift",
                    root / "tests/NavigationCheck.swift", "-o", binary], check=True, timeout=60)
    subprocess.run([binary, tmp_path], check=True, timeout=12)
    if project := os.environ.get("PCC_NAVIGATION_PROJECT"):
        subprocess.run([binary, project, "--verify-cli"], check=True, timeout=12)


@pytest.mark.skipif(sys.platform != "darwin" or not shutil.which("xcrun"), reason="requires AppKit")
def test_workspace_keeps_native_selection_scroll_and_undo_per_document(tmp_path):
    root = Path(__file__).resolve().parents[1]
    gui = Path(os.environ.get("PCC_GUI_ROOT", root.parent / "pcc-gui")) / "pcc_gui/native/apple"
    shared = [gui / name for name in ("MountBatch.swift", "AppleApplication.swift", "DocumentWorkspace.swift")]
    binary = tmp_path / "workspace"
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", *shared,
                    *sorted((root / "apple").glob("*.swift")), root / "tests/WorkspaceCheck.swift",
                    "-o", binary], check=True, timeout=90)
    subprocess.run([binary, tmp_path], check=True, timeout=15)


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
