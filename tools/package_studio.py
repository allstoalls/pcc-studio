"""Build a local arm64 Studio app or the embeddable Apple UI framework.

PCC owns the Python executable. Xcode compiles the Swift host, packages the
framework and signs local bundles. Provisioning is an explicit device step.
"""

import os
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
GUI = Path(os.environ.get("PCC_GUI_ROOT", ROOT.parent / "pcc-gui"))
sys.path.insert(0, str(GUI / "tools"))
try:
    from package_apple import options, package
finally:
    sys.path.pop(0)


if __name__ == "__main__":
    parser = options(__doc__, "org.allstoalls.pcc.studio")
    parser.add_argument("--program", type=Path, help="run this trusted source at launch")
    args = parser.parse_args()
    if not args.program:
        args.url_scheme = args.url_scheme or ["pccstudio"]
        args.document_type = args.document_type or ["public.python-script", "public.folder"]
    package(args, host=ROOT / "apple", module="PCCStudio",
            callback="studio_commit", entry=ROOT / "studio" / "pcc_studio_main.py")
