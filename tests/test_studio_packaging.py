from pathlib import Path
import runpy
import subprocess
import sys

import pytest


def test_package_help():
    tool = Path(__file__).resolve().parents[1] / "tools/package_studio.py"
    result = subprocess.run([sys.executable, tool, "--help"], capture_output=True, text=True, timeout=15)
    assert result.returncode == 0, result.stderr
    assert "--program" in result.stdout
    assert "--engine" in result.stdout
    assert "--document-type" in result.stdout and "--url-scheme" in result.stdout
    assert "--package-site" in result.stdout


def test_package_site_keeps_sources_data_and_pcc_extensions(tmp_path):
    script = Path(__file__).resolve().parents[1] / "tools/package_studio.py"
    copy_site = runpy.run_path(str(script))["copy_site"]
    site = tmp_path / "input"
    package = site / "example"
    package.mkdir(parents=True)
    for name in ("__init__.py", "font.dat", "_demo.pcc3-pcc_native-macosx_14_0_arm64.so", "old.pyc"):
        (package / name).write_bytes(name.encode())
    out = tmp_path / "site-packages"
    copy_site(site, out)
    assert sorted(p.name for p in (out / "example").iterdir()) == [
        "__init__.py", "_demo.pcc3-pcc_native-macosx_14_0_arm64.so", "font.dat"
    ]
    assert (out / "example/font.dat").read_bytes() == b"font.dat"


@pytest.mark.parametrize("name", ["demo.cpython-315-darwin.so", "demo.pcc3-pcc_native-linux_aarch64.so",
                                  "demo.pyd", "demo.dylib", "link.py"])
def test_package_site_rejects_host_binaries_and_links(tmp_path, name):
    script = Path(__file__).resolve().parents[1] / "tools/package_studio.py"
    copy_site = runpy.run_path(str(script))["copy_site"]
    site = tmp_path / "input"
    site.mkdir()
    if name == "link.py":
        (site / name).symlink_to(script)
    else:
        (site / name).write_bytes(b"foreign")
    with pytest.raises(ValueError):
        copy_site(site, tmp_path / "output")
    assert not (tmp_path / "output").exists()
