"""The native navigation and rename contracts also exercised by the hosted workspace."""

from pathlib import Path
import sys

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "desktop"))
from studio_workspace import Document, Index, listing, module_path, position, resolve, utf16, write_file


def test_lazy_expansion_and_imports(tmp_path):
    root = str(tmp_path.resolve())
    package = tmp_path / "pkg"
    package.mkdir()
    helper = package / "helper.py"
    source = "def double(value):\n    return value * 2\n"
    helper.write_text(source)
    for name in ("build", "projects", ".venv"):
        (tmp_path / name).mkdir()
        (tmp_path / name / "skip.py").write_text("")
    (tmp_path / "link.py").symlink_to(helper)
    assert listing(root, set()) == [(str(package), 0, True)]
    assert listing(root, {str(package)}, "helper")[-1] == (str(helper), 1, False)
    main = str(package / "main.py")
    assert module_path(root, main, "link") is None
    assert module_path(root, main, "../escape") is None
    code = '''from .helper import double as scale
import pkg.helper as fn
# scale(1)
print("é🙂", scale(1))
print(fn.double(2))
class Item:
    def get(self): pass
    def run(self): return self.get()
'''
    loc = code.index("scale(1))")
    assert position(code, utf16(code[:loc])) == loc
    for cursor in (loc, code.index("double(2)")):
        assert resolve(root, main, code, cursor, {}) == (str(helper), 4, 1, "double")
    assert resolve(root, main, code, loc, {str(helper): "\n" + source})[2] == 2
    assert resolve(root, main, code, code.index("# scale") + 2, {}) is None
    assert resolve(root, main, code, code.index("self.get") + 5, {})[0] == main


def test_rename_checks_every_document_before_writing(tmp_path):
    one = str(tmp_path / "main.py")
    two = str(tmp_path / "helper.py")
    code = "from helper import twice\n# twice\nprint('twice', twice(2))\nname = \"\"\"\ntwice\n\"\"\"\n"
    helper = "def twice(n):\n    return 2 * n\n"
    write_file(one, code, None)
    write_file(two, helper, None)
    index = Index({one: code, two: helper})
    hits = index.references("twice")
    assert [h[-1] for h in hits] == [1, 1, 3]
    assert hits[0][1] == two and hits[0][0] is False
    selected = {(h[1], h[2]) for h in hits}
    edits = index.rename("twice", "double", selected)
    assert edits[one] == code.replace("import twice", "import double").replace("twice(2)", "double(2)")
    Path(two).write_text("changed")
    with pytest.raises(ValueError):
        index.apply(edits)
    assert Path(one).read_text() == code
    Path(two).write_text(helper)
    index.apply(edits)
    assert Path(two).read_text() == helper.replace("twice", "double")


def test_save_conflict_and_unsaved_copy(tmp_path):
    path = str(tmp_path / "document.py")
    doc = Document("document.py", "")
    doc.text = "x = 1\n"
    doc.save(path)
    assert not doc.changed()
    doc.text = "x = 2\n"
    doc.save()
    assert Path(path).read_text() == doc.text
    Path(path).write_text("y = 42\n")
    doc.text = "x = 3\n"
    with pytest.raises(ValueError):
        doc.save()
    assert doc.changed() and Path(path).read_text() == "y = 42\n"


def test_native_package_has_no_framework_dependency(tmp_path):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
    try:
        from package_pcc_studio import install_sources
        install_sources(tmp_path)
        assert {p.name for p in (tmp_path / "studio").iterdir()} == {
            "pcc_gui_appkit.py", "studio_desktop.py", "studio_process.py", "studio_workspace.py"}
        assert not (tmp_path / "Frameworks").exists()
    finally:
        sys.path.pop(0)
