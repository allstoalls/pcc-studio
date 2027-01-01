"""Build a local arm64 Studio app or the embeddable Apple UI framework.

PCC owns the Python executable. Xcode compiles the Swift host, packages the
framework and signs local bundles. Provisioning is an explicit device step.
"""

from copy import copy
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
GUI = Path(os.environ.get("PCC_GUI_ROOT", ROOT.parent / "pcc-gui"))
sys.path.insert(0, str(GUI / "tools"))
try:
    from package_apple import options, package, sign
finally:
    sys.path.pop(0)


def copy_site(source, destination):
    """Copy a trusted, staged Mac package tree without host extension files."""
    source, destination = Path(source).absolute(), Path(destination).absolute()
    if not source.is_dir() or source.is_symlink() or destination.resolve().is_relative_to(source.resolve()):
        raise ValueError("expected an independent package directory")
    for path in source.rglob("*"):
        if path.is_symlink() or not (path.is_dir() or path.is_file()):
            raise ValueError(f"expected regular package files: {path.name}")
        if path.suffix.lower() in (".dylib", ".dll", ".pyd", ".so") and not re.fullmatch(
                r"[A-Za-z_]\w*\.pcc3-pcc_native-macosx_\d+_0_arm64\.so", path.name):
            raise ValueError(f"expected a PCC native Mac extension: {path.name}")
    shutil.copytree(source, destination, ignore=shutil.ignore_patterns("__pycache__", "*.pyc", "*.pyo"))


def build(args):
    settings = dict(host=ROOT / "apple", module="PCCStudio",
                    callback="studio_commit", entry=ROOT / "studio" / "pcc_studio_main.py")
    if args.package_site is None:
        return package(args, **settings)
    if args.target != "mac" or args.xcframework:
        raise ValueError("--package-site is only supported by the Mac application")
    destination = args.out.absolute()
    if destination.exists() or destination.is_symlink():
        raise ValueError("choose a new output path")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as work:
        staged = copy(args)
        staged.out = Path(work) / destination.name
        package(staged, **settings)
        copy_site(args.package_site, staged.out / "Contents" / "Resources" / "site-packages")
        sign(staged.out, args.identity, args.entitlements)
        staged.out.rename(destination)


if __name__ == "__main__":
    parser = options(__doc__, "org.allstoalls.pcc.studio")
    parser.add_argument("--program", type=Path, help="run this trusted source at launch")
    parser.add_argument("--package-site", type=Path, help="include trusted PCC packages in the Mac app")
    args = parser.parse_args()
    if not args.program:
        args.url_scheme = args.url_scheme or ["pccstudio"]
        args.document_type = args.document_type or ["public.python-script", "public.folder"]
    build(args)
