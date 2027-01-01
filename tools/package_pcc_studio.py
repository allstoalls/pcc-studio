"""Build the independent, PCC-owned macOS application."""

import argparse
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile

from package_studio import ROOT, GUI, copy_site

sys.path.insert(0, str(GUI / "tools"))
try:
    from package_apple import metadata, run, sign, stamp_host_sdk
finally:
    sys.path.pop(0)


def validate_engine(binary):
    libs = subprocess.check_output(["xcrun", "otool", "-L", binary], text=True, timeout=20)
    if any(name in libs.lower() for name in ("libpython", "libswift", "pccstudio.framework")):
        raise ValueError("Expected the standalone PCC entry")
    data = binary.read_bytes()
    if b"PCCStudio.framework/PCCStudio" in data or b"studio_desktop" not in data:
        raise ValueError("Compile studio/pcc_studio_native.py for this package")


def install_sources(resources):
    modules = resources / "studio"
    modules.mkdir()
    sources = [ROOT / "desktop" / name for name in ("studio_desktop.py", "studio_process.py", "studio_workspace.py")]
    sources.append(GUI / "pcc_gui" / "pcc_gui_appkit.py")
    for path in sources:
        if not path.is_file() or path.is_symlink():
            raise ValueError(f"missing application module {path}")
        shutil.copy2(path, modules / path.name)


def prepare_modules(binary, modules, stage):
    """Let the target PCC executable cache its own bundled modules before signing."""
    request = stage / "load_modules.py"
    request.write_text(
        'import sys\n'
        'assert sys.implementation.name == "pcc"\n'
        'sys.dont_write_bytecode = False\n'
        'import studio_desktop, studio_workspace, studio_process, pcc_gui_appkit\n'
        'print("Loaded Studio modules")\n'
    )
    env = {k: v for k, v in os.environ.items()
           if not k.startswith(("PCC_", "PYTHON"))}
    env["PATH"] = "/nonexistent"
    result = subprocess.run([binary, "--studio-file", request, modules],
                            env=env, cwd=stage, capture_output=True, text=True, timeout=45)
    if result.returncode or "Loaded Studio modules" not in result.stdout:
        raise ValueError("PCC module import failed: " + (result.stderr + result.stdout)[:1000])


def package(destination, engine=None, site=None):
    destination = destination.absolute()
    if destination.suffix != ".app" or os.path.lexists(destination):
        raise ValueError("Choose a new .app destination")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as working:
        stage = Path(working)
        app = stage / destination.name
        contents = app / "Contents"
        resources = contents / "Resources"
        binary = contents / "MacOS" / "PCCStudio"
        binary.parent.mkdir(parents=True)
        resources.mkdir()
        if not engine:
            engine = stage / "engine"
            env = dict(os.environ, PCC_PACKAGE_SITE=os.pathsep.join((str(ROOT / "studio"), str(GUI / "pcc_gui"))))
            run(sys.executable, "-B", "-m", "pcc", "--backend=self", "-o", engine,
                ROOT / "studio" / "pcc_studio_native.py", env=env, timeout=1800)
        validate_engine(engine)
        stamp_host_sdk(engine, binary, "mac", "main")
        binary.chmod(0o755)
        info = metadata("PCC Studio", "PCCStudio", "org.allstoalls.pcc.studio.native", "mac", "APPL")
        info["NSPrincipalClass"] = "NSApplication"
        info["CFBundleShortVersionString"] = "0.2"
        (contents / "Info.plist").write_bytes(plistlib.dumps(info))
        install_sources(resources)
        if site:
            copy_site(site, resources / "site-packages")
        # The SDK stamp changes the executable's signature. Sign the binary
        # before the first import, then seal its resources and verify a reload.
        sign(binary)
        prepare_modules(binary, resources / "studio", stage)
        sign(app)
        prepare_modules(binary, resources / "studio", stage)
        run("codesign", "--verify", "--strict", "--deep", app)
        app.rename(destination)
    return destination


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--engine", type=Path, help="a precompiled pcc_studio_native.py executable")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--package-site", type=Path, help="trusted PCC sources and native extensions")
    args = parser.parse_args()
    print(package(args.out, args.engine, args.package_site))
