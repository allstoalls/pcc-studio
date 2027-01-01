"""On-demand Python navigation, documents, and conflict-checked edits."""

import io
import keyword
import os
import tokenize

SKIP = {"build", "dist", "node_modules", "projects", "vendor", "venv", "__pycache__",
        "build_owned", "target", "output", "site-packages", "DerivedData"}
MAX_BYTES = 4 * 1024 * 1024


def utf16(text):
    return len(text.encode("utf-16-le")) // 2


def position(text, index):
    data = text.encode("utf-16-le")
    return len(data[:max(0, index) * 2].decode("utf-16-le", "ignore"))


def read_file(path):
    if os.path.islink(path) or not os.path.isfile(path):
        raise ValueError("Choose a regular source file.")
    with open(path, "rb") as stream:
        data = stream.read(MAX_BYTES + 1)
    if len(data) > MAX_BYTES or b"\0" in data:
        raise ValueError("Choose a UTF-8 text file up to 4 MiB.")
    return data.decode("utf-8")


def write_file(path, text, baseline):
    """Never replace another writer's edit or silently overwrite a new file."""
    if baseline is None:
        with open(path, "xb") as stream:
            stream.write(text.encode("utf-8"))
        return
    if read_file(path) != baseline:
        raise ValueError(os.path.basename(path) + " changed on disk. Your edits remain open.")
    if text == baseline:
        return
    import tempfile
    import stat
    mode = stat.S_IMODE(os.stat(path).st_mode)
    fd, staged = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".pcc-studio-")
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(text.encode("utf-8"))
        os.chmod(staged, mode)
        if read_file(path) != baseline:
            raise ValueError("The file changed while saving.")
        os.replace(staged, path)
    finally:
        if os.path.isfile(staged):
            os.unlink(staged)


def children(folder):
    folders, files = [], []
    for name in os.listdir(folder):
        if name.startswith(".") or name in SKIP:
            continue
        path = os.path.join(folder, name)
        if os.path.islink(path):
            continue
        if os.path.isdir(path):
            folders.append(path)
        elif name.endswith((".py", ".pyi", ".pyw")) and os.path.isfile(path):
            files.append(path)
    return sorted(folders, key=str.lower), sorted(files, key=str.lower)


def listing(folder, expanded, query="", depth=0):
    folders, files = children(folder)
    result = []
    for sub in folders:
        nested = listing(sub, expanded, query, depth + 1) if sub in expanded else []
        if nested or query in os.path.basename(sub).lower():
            result.append((sub, depth, True))
            result.extend(nested)
    for path in files:
        if query in os.path.basename(path).lower():
            result.append((path, depth, False))
    return result


class Document:
    def __init__(self, name, text, path=None):
        self.path = path
        self.name = name
        self.text = text
        self.baseline = text if path else None
        self.initial = text
        self.view = ""

    def changed(self):
        return self.text != (self.initial if self.baseline is None else self.baseline)

    def save(self, path=None):
        target = path or self.path
        if not target:
            raise ValueError("Choose a file name first.")
        write_file(target, self.text, self.baseline if target == self.path else None)
        self.path = target
        self.name = os.path.basename(target)
        self.baseline = self.text


def lex(text):
    """Token offsets are Python characters. Convert only at the native boundary."""
    starts = [0]
    for line in text.splitlines(True):
        starts.append(starts[-1] + len(line))
    result = []
    try:
        for t in tokenize.generate_tokens(io.StringIO(text).readline):
            if t.type in (tokenize.NAME, tokenize.STRING, tokenize.NUMBER, tokenize.COMMENT, tokenize.OP):
                start = starts[t.start[0] - 1] + t.start[1]
                result.append((t.type, t.string, start, t.start[0]))
    except (tokenize.TokenError, IndentationError, SyntaxError):
        pass
    return result


def names(text):
    hits = []
    previous = ""
    tokens = lex(text)
    for i, (kind, word, start, line) in enumerate(tokens):
        if kind == tokenize.NAME and not keyword.iskeyword(word):
            after = tokens[i + 1][1] if i + 1 < len(tokens) else ""
            hits.append((word, start, line, previous in ("def", "class") or after == "="))
        previous = word
    return hits


def token_at(text, cursor):
    for word, start, line, definition in names(text):
        if start <= cursor <= start + len(word):
            return word, start
    return "", 0


def module_path(root, file, name):
    if root:
        root = os.path.realpath(root)
    base = root
    if name.startswith("."):
        if not root:
            return None
        base = os.path.dirname(file)
        name = name[1:]
        while name.startswith("."):
            base = os.path.dirname(base)
            name = name[1:]
    if not name or not base or name.count(".") >= 48:
        return None
    for part in name.split("."):
        if not part.isidentifier() or part in SKIP:
            return None
        base = os.path.join(base, part)
        if os.path.islink(base):
            return None
    for candidate in (base + ".py", os.path.join(base, "__init__.py")):
        if root and os.path.commonpath([root, os.path.realpath(candidate)]) != root:
            continue
        if os.path.isfile(candidate) and not os.path.islink(candidate):
            return candidate
    return None


def resolve(root, file, text, cursor, overlays):
    """Follow only the named import, using live document text before disk."""
    word, start = token_at(text, cursor)
    if not word:
        return None
    prefix = text[:start].split("\n")[-1]
    qualifier = ""
    if prefix.endswith("."):
        end = len(prefix) - 1
        i = end
        while i and (prefix[i - 1].isalnum() or prefix[i - 1] == "_"):
            i -= 1
        qualifier = prefix[i:end]
    target = file
    import ast
    try:
        tree = ast.parse(text)
    except SyntaxError:
        tree = None
    if tree:
        for node in ast.walk(tree):
            if isinstance(node, ast.ImportFrom) and not qualifier:
                for alias in node.names:
                    if word == (alias.asname or alias.name):
                        module = "." * node.level + (node.module or "")
                        hit = module_path(root, file, module)
                        if hit:
                            target, word = hit, alias.name
            if isinstance(node, ast.Import) and qualifier:
                for alias in node.names:
                    if qualifier == (alias.asname or alias.name.split(".")[-1]):
                        hit = module_path(root, file, alias.name)
                        if hit:
                            target = hit
    source = text if target == file else overlays.get(target)
    if source is None:
        source = read_file(target)
    # A module import addresses a top-level definition. Avoid tokenizing
    # every function body to discover one declaration in a large module.
    if target != file:
        try:
            body = ast.parse(source).body
        except SyntaxError:
            body = []
        for node in body:
            if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
                found = node.name == word
            elif isinstance(node, ast.Assign):
                found = any(isinstance(item, ast.Name) and item.id == word for item in node.targets)
            elif isinstance(node, ast.AnnAssign):
                found = isinstance(node.target, ast.Name) and node.target.id == word
            else:
                continue
            if found:
                lines = source.splitlines(True)
                line = node.lineno
                begin = sum(map(len, lines[:line-1]))
                for typ, spelling, offset, _ in lex(lines[line-1]):
                    if spelling == word:
                        return target, begin + offset, line, word
    for symbol, begin, line, declaration in names(source):
        if declaration and symbol == word:
            return target, begin, line, word
    return None


class Index:
    """Explicit reference previews use the user's selected files only."""
    def __init__(self, sources):
        self.sources = dict(sources)
        self.symbols = {}
        for path in self.sources:
            for word, start, line, definition in names(self.sources[path]):
                self.symbols.setdefault(word, []).append((not definition, path, start, line))

    def references(self, word):
        return sorted(self.symbols.get(word, []))

    def rename(self, word, new, selected):
        if not new.isidentifier() or keyword.iskeyword(new) or new in self.symbols or not selected:
            raise ValueError("Choose a new, unused Python identifier.")
        edits = {}
        for _, path, start, _ in sorted(self.references(word), key=lambda row: -row[2]):
            if (path, start) in selected:
                text = edits.get(path, self.sources[path])
                edits[path] = text[:start] + new + text[start + len(word):]
        return edits

    def apply(self, edits):
        for path in edits:
            if read_file(path) != self.sources[path]:
                raise ValueError("A file changed after the preview.")
        for path in edits:
            write_file(path, edits[path], self.sources[path])
