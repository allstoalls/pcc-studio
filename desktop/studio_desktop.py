"""Studio's Mac application, using the PCC GUI AppKit controls."""

import os
import time

from pcc_gui_appkit import Window, P, I, U, B, Range, Rect
from studio_workspace import Document, read_file, listing, lex, resolve, utf16, position
from studio_process import Process

PANEL = ("F6F7F9", "20232A")
SIDE = ("EFF1F5", "1C1F25")
BASE = ("FFFFFF", "16191F")
BAR = ("F1F3F6", "242830")
LINE = ("DDE0E5", "30343D")
INK = ("242833", "E3E6EB")
SUB = ("606C7C", "999FAD")
GREEN = ("19754C", "71E0AC")
BLUE = ("225ABD", "86B7FF")
PURPLE = ("8B309F", "C6A2FE")
SELECT = ("D8E6FD", "343D50")

SAMPLE = '''import numpy as np

# Work with arrays in the PCC console
x = np.arange(5)
print("Squares", x ** 2)

matrix = np.array([[2., 0.], [0., 4.]])
vector = np.array([6., 8.])
print("Solution", np.linalg.solve(matrix, vector))
'''
HELLO = '''def squares(count):
    return [n ** 2 for n in range(count)]

print("Hello from PCC")
print(squares(5))
'''


class Studio:
    def __init__(self, resources):
        self.site = os.path.join(resources, "site-packages")
        self.win = Window("PCC Studio", 1140, 760, (840, 550))
        self.a = self.win.api
        self.project = ""
        self.expanded = set()
        self.files = []
        self.row_keys = []
        self.filter = ""
        self.serial = 0
        self.docs = []
        self.current = None
        self.tabs = []
        self.history = []
        self.forward = []
        self.run = Process()
        self.terminal = Process()
        self.job = None
        self.logs = "PCC console ready\n"
        self.pending = ""
        self.sidebar = True
        self.bottom = True
        self.mode = "console"
        self.ir = ""
        self.last_check = 0
        self.last_theme = 0
        self.last_location = None
        self.query_open = False
        self.close_requested = False
        self._controls()

    def _controls(self):
        w, a = self.win, self.a
        w.add_menu("PCC Studio", [("About PCC Studio", "orderFrontStandardAboutPanel:", ""),
                                  None, ("Hide PCC Studio", "hide:", "h"), ("Quit PCC Studio", "quit", "q")])
        w.add_menu("File", [("New Script", "new", "n"), ("Open File…", "open", "o"),
                            ("Open Folder…", "folder", "+o"), None, ("Save", "save", "s"),
                            ("Save As…", "saveAs", "+s"), ("Close Tab", "closeTab", "w")])
        w.add_menu("Edit", [("Undo", "undo:", "z"), ("Redo", "redo:", "+z"), None,
                            ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"),
                            ("Select All", "selectAll:", "a"), None, ("Find…", "find", "f"),
                            ("Find Next", "next", "g")])
        w.add_menu("View", [("Toggle Navigator", "sidebar", "1"), ("Toggle Console", "toggle", "j"),
                            ("Next Tab", "nextTab", "+]"), ("Previous Tab", "prevTab", "+[")])
        w.add_menu("Navigate", [("Go to Definition", "definition", "b"), ("Back", "back", "["),
                                ("Forward", "forward", "]")])
        w.add_menu("Run", [("Run File", "run", "\r"), ("Stop", "stop", "."),
                           ("Show Compiler IR", "inspect", "+i"), ("Reset Console", "reset", "+k")])
        w.add_menu("Window", [("Minimize", "performMiniaturize:", "m"), ("Zoom", "performZoom:", "")])
        for key, color in (("canvas", BASE), ("rail", SIDE), ("top", PANEL), ("tabs", SIDE),
                           ("divider", LINE), ("edge", LINE), ("barline", LINE), ("lower", ("FBFCFE", "12151A")),
                           ("lowerline", LINE), ("tool", PANEL), ("promptline", LINE), ("bottom", BAR)):
            w.box(key, color)
        w.button("sidebar", "", "sidebar.left", "Toggle navigator")
        w.button("back", "", "chevron.left", "Go back")
        w.button("forward", "", "chevron.right", "Go forward")
        w.label("folderTitle", "Workspace", 13, INK, 0.3)
        w.button("folder", "", "folder.badge.plus", "Open folder")
        w.button("open", "", "doc", "Open file")
        w.button("new", "", "plus", "New script")
        w.label("heading", "EXPLORER", 11, SUB, 0.45)
        w.field("filter", "Filter files", True)
        self.file_scroll = w.scroll("fileScroll", SIDE)
        self.list_view = a.call(a.alloc("NSView"), "initWithFrame:", P, (Rect,), Rect(0, 0, 220, 500))
        a.put(self.file_scroll, "setDocumentView:", self.list_view)
        a.release(self.list_view)
        w.button("env", " PCC   ·   arm64", "cpu", "Runtime environment")
        w.label("breadcrumb", "", 13, INK, 0.22)
        w.button("definition", "", "arrow.turn.down.right", "Go to definition  ⌘B")
        w.button("save", "", "square.and.arrow.down", "Save  ⌘S")
        w.button("inspect", " IR", "chevron.left.forwardslash.chevron.right", "Show compiler IR")
        run = w.button("run", " Run", "play.fill", "Run  ⌘Return", size=13, weight=0.4)
        a.put(run, "setBordered:", True, B)
        a.put(run, "setBezelColor:", a.get(a.cls("NSColor"), "controlAccentColor"))
        w.button("stop", "", "stop.fill", "Stop  ⌘.")
        w.button("find", "", "magnifyingglass", "Find  ⌘F")
        w.field("query", "Find in file")
        w.button("next", "Next", "chevron.down", "Find next")
        w.button("dismiss", "", "xmark", "Close find")
        w.button("console", " Console", "terminal", "Console", weight=0.25)
        w.button("ir", " Compiler IR", "chevron.left.forwardslash.chevron.right", "Compiler IR")
        w.button("plot", " Preview", "chart.xyaxis.line", "Preview")
        w.button("reset", "", "arrow.counterclockwise", "Reset console and variables")
        w.button("toggle", "", "chevron.down", "Toggle console")
        w.label("status", "Ready", 12, GREEN)
        w.editor("output", ("FBFCFE", "12151A"), 13, False, (14, 10), ("263247", "D4DEE8"))
        w.add("image", "NSImageView")
        w.label("prompt", ">>>", 13, GREEN, 0.25, True)
        w.field("command", "Python expression")
        w.button("submit", "", "return", "Evaluate")
        w.label("engine", "●   PCC Native", 11, GREEN, 0.25)
        w.label("notice", "", 11, SUB)
        w.label("position", "", 11, SUB, 0.0, True)
        w.label("language", "UTF-8     Python", 11, SUB)
        w.write("output", self.logs)
        self.rail_keys = ("rail", "heading", "new", "open", "folder", "filter", "fileScroll", "env", "divider")
        self.refresh_files()

    def layout(self, width, height):
        w = self.win
        left = 232 if self.sidebar else 0
        main = width - left
        foot = height - 25
        split = foot - (max(183, int(height * 0.32)) if self.bottom else 35)
        self.content_top = 84 + (35 if self.query_open else 0)
        self.content_bottom = split
        w.place("canvas", 0, 0, width, height)
        w.place("rail", 0, 0, left, foot)
        w.place("top", 0, 0, width, 48)
        w.place("barline", 0, 47, width, 1)
        w.place("sidebar", 11, 8, 31, 30)
        w.place("folderTitle", 51, 15, 162, 20)
        w.place("back", left + 8 if left else 218, 9, 25, 30)
        w.place("forward", left + 35 if left else 245, 9, 25, 30)
        w.place("breadcrumb", left + 73 if left else 285, 15, max(80, width - (left + 73 if left else 285) - 296), 22)
        w.place("definition", width-280, 8, 32, 31)
        w.place("save", width-245, 8, 32, 31)
        w.place("inspect", width-201, 8, 58, 31)
        w.place("stop", width-139, 8, 30, 31)
        w.place("run", width-104, 6, 95, 36)
        for key in self.rail_keys:
            w.hidden(key, not self.sidebar)
        if left:
            w.place("heading", 17, 65, 92, 18)
            w.place("folder", 126, 56, 31, 31)
            w.place("open", 159, 56, 28, 31)
            w.place("new", 189, 56, 31, 31)
            w.place("filter", 13, 95, 206, 26)
            w.place("fileScroll", 0, 134, left-1, foot-181)
            w.place("env", 9, foot-39, 136, 32)
            w.place("divider", left-1, 48, 1, foot-48)
            self.file_layout()
        w.place("tabs", left, 48, main, 36)
        w.place("edge", left, 83, main, 1)
        w.place("find", width-43, 51, 34, 29)
        self.tab_layout(left, main)
        for k in ("query", "next", "dismiss"):
            w.hidden(k, not self.query_open)
        w.place("query", left+14, 90, main-128, 25)
        w.place("next", width-106, 88, 64, 28)
        w.place("dismiss", width-39, 88, 29, 28)
        for doc in self.docs:
            w.place(doc.view, left, self.content_top, main, split-self.content_top)
            w.hidden(doc.view, doc is not self.current)
        w.place("lower", left, split, main, foot-split)
        w.place("tool", left, split, main, 35)
        w.place("lowerline", left, split, main, 1)
        for key, x, length in (("console", 7, 96), ("ir", 109, 113), ("plot", 225, 96)):
            w.place(key, left+x, split+3, length, 28)
            self.a.put(w.views[key], "setContentTintColor:", self.a.color(INK if self.mode == key else SUB))
        w.place("status", width-204, split+10, 114, 18)
        w.place("reset", width-79, split+3, 34, 28)
        w.place("toggle", width-41, split+3, 31, 28)
        prompt = self.bottom and self.mode == "console"
        for key in ("command", "prompt", "submit", "promptline"):
            w.hidden(key, not prompt)
        w.hidden("output", not self.bottom or self.mode == "plot")
        w.hidden("image", not self.bottom or self.mode != "plot")
        w.place("output", left, split+35, main, foot-split-(74 if prompt else 35))
        w.place("image", left+10, split+41, main-20, foot-split-48)
        w.place("promptline", left, foot-39, main, 1)
        w.place("prompt", left+18, foot-29, 36, 20)
        w.place("command", left+56, foot-28, main-104, 24)
        w.place("submit", width-47, foot-35, 37, 31)
        w.place("bottom", 0, foot, width, 25)
        w.place("engine", 15, foot+5, 129, 18)
        w.place("notice", 152, foot+5, width-450, 18)
        w.place("position", width-287, foot+5, 152, 18)
        w.place("language", width-116, foot+5, 110, 18)

    def relayout(self):
        if self.win.size:
            self.layout(*self.win.size)

    def file_layout(self):
        height = max(1, len(self.files) * 29, int(self.a.rect(self.file_scroll).h))
        self.a.frame(self.list_view, 0, 0, 231, height)
        for i, key in enumerate(self.row_keys):
            offset = 10 + self.files[i][1] * 13
            self.a.frame(self.win.views[key], offset, height-28-i*29, 218-offset, 27)

    def refresh_files(self):
        w, a = self.win, self.a
        for key in self.row_keys:
            w.remove(key)
        self.row_keys.clear()
        if self.project:
            self.files = listing(self.project, self.expanded, self.filter)
        else:
            self.files = [(d.path or d.name, 0, False) for d in self.docs
                          if self.filter in d.name.lower()]
        w.write("folderTitle", os.path.basename(self.project) if self.project else "Workspace")
        for i, (path, depth, folder) in enumerate(self.files):
            key = "row" + str(i)
            icon = "folder.fill" if folder else "doc.text"
            if folder and path in self.expanded:
                icon = "folder"
            v = w.button(key, "  " + os.path.basename(path), icon, "", self.list_view)
            a.put(v, "setAlignment:", 0, I)
            a.put(v, "setLineBreakMode:", 4, U)
            self.row_keys.append(key)
            active = self.current and path == (self.current.path or self.current.name)
            if active:
                a.background(v, SELECT, 5)
            a.put(v, "setContentTintColor:", a.color(BLUE if folder or active else ("546074", "B4BCCB")))
        if w.size:
            self.file_layout()
            bounds = a.rect(self.list_view)
            a.call(self.list_view, "scrollRectToVisible:", B, (Rect,), Rect(0, bounds.h-1, 1, 1))

    def tab_layout(self, left, main):
        available = main - 48
        count = min(len(self.tabs), max(1, available // 119))
        start = max(0, self.docs.index(self.current)-count+1) if self.current else 0
        size = min(198, available // max(count, 1))
        for i, (tab, close) in enumerate(self.tabs):
            visible = start <= i < start+count
            self.win.hidden(tab, not visible)
            self.win.hidden(close, not visible)
            self.win.place(tab, left+3+(i-start)*size, 50, size-29, 32)
            self.win.place(close, left+(i-start+1)*size-26, 53, 23, 25)

    def refresh_tabs(self):
        for tab, close in self.tabs:
            self.win.remove(tab)
            self.win.remove(close)
        w, a = self.win, self.a
        self.tabs.clear()
        for i, doc in enumerate(self.docs):
            tab, close = "doc"+str(i), "close"+str(i)
            label = "  " + doc.name + (" •" if doc.changed() else "")
            v = w.button(tab, label, "doc.text", "", size=12, weight=0.25)
            a.put(v, "setLineBreakMode:", 4, U)
            a.put(v, "setContentTintColor:", a.color(BLUE if doc is self.current else SUB))
            if doc is self.current:
                a.background(v, SELECT, 5)
            w.button(close, "", "xmark", "Close " + doc.name, size=11)
            self.tabs.append((tab, close))
        w.write("breadcrumb", self.current.name if self.current else "PCC Studio")
        self.refresh_files()
        self.relayout()

    def show_document(self, doc):
        if doc not in self.docs:
            self.serial += 1
            doc.view = "editor" + str(self.serial)
            self.win.editor(doc.view, BASE, 14, True, (19, 17), INK)
            self.win.write(doc.view, doc.text)
            self.docs.append(doc)
            self.highlight(doc)
        self.current = doc
        self.last_location = None
        self.refresh_tabs()
        self.win.focus(doc.view)

    def highlight(self, doc):
        import keyword
        import tokenize
        a = self.a
        view = self.win.editors[doc.view]
        layout = a.get(view, "layoutManager")
        name = a.text("NSColor")
        text = doc.text
        if not text or len(text) > 65000:
            return
        length = utf16(text)
        a.call(layout, "removeTemporaryAttribute:forCharacterRange:", None, (P, Range), name, Range(0, length))
        colors = {tokenize.NUMBER: ("A05816", "F2B987"), tokenize.STRING: ("1C784D", "9CD8A7"), tokenize.COMMENT: ("586980", "9BA8BC")}
        special = {"print", "range", "list", "int", "float", "str", "len", "dict", "set", "bytes", "type", "sum"}
        tints = {}
        last = 0
        offset = 0
        for kind, word, start, _ in lex(text)[:1600]:
            color = colors.get(kind)
            if kind == tokenize.NAME:
                if keyword.iskeyword(word):
                    color = PURPLE
                elif word in special:
                    color = BLUE
            if color:
                if color not in tints:
                    tints[color] = a.color(color)
                offset += utf16(text[last:start])
                last = start
                a.call(layout, "addTemporaryAttribute:value:forCharacterRange:", None, (P, P, Range),
                       name, tints[color], Range(offset, utf16(word)))

    def sync(self):
        doc = self.current
        if doc:
            text = self.win.read(doc.view)
            if text != doc.text:
                dirty = doc.changed()
                doc.text = text
                if dirty != doc.changed():
                    self.refresh_tabs()
                self.highlight(doc)

    def open_file(self, path):
        path = os.path.abspath(path)
        self.sync()
        for doc in self.docs:
            if doc.path == path:
                self.show_document(doc)
                return
        self.show_document(Document(os.path.basename(path), read_file(path), path))

    def open_folder(self, path):
        path = os.path.realpath(path)
        if not os.path.isdir(path):
            raise ValueError("Choose a project directory.")
        self.sync()
        self.project = path
        self.filter = ""
        self.win.write("filter", "")
        self.expanded.clear()
        self.sidebar = True
        self.refresh_files()
        self.relayout()
        self.win.write("notice", str(len(self.files)) + " entries  ·  " + path)

    def save(self, doc, choose=False):
        self.sync()
        destination = doc.path
        if not destination or choose:
            destination = self.win.choose(save_as=doc.name)
            if not destination:
                return False
            if not os.path.exists(destination) and not destination.endswith((".py", ".pyw", ".pyi")):
                destination += ".py"
        doc.save(destination)
        self.win.write("notice", "Saved " + doc.name)
        self.refresh_tabs()
        return True

    def close_tab(self, doc):
        self.sync()
        if doc.changed() and not self.save(doc):
            return
        i = self.docs.index(doc)
        self.docs.remove(doc)
        self.win.remove(doc.view)
        self.history = [entry for entry in self.history if entry[0] is not doc]
        self.forward = [entry for entry in self.forward if entry[0] is not doc]
        if not self.docs:
            self.show_document(Document("Untitled.py", ""))
        elif doc is self.current:
            self.show_document(self.docs[min(i, len(self.docs)-1)])
        else:
            self.refresh_tabs()

    def save_before_close(self):
        self.sync()
        for doc in self.docs:
            if doc.changed() and not self.save(doc):
                return False
        return True

    def selection(self):
        return self.a.call(self.win.editors[self.current.view], "selectedRange", Range)

    def jump(self):
        self.sync()
        doc = self.current
        location = self.selection().start
        root = self.project or (os.path.dirname(doc.path) if doc.path else None)
        paths = {d.path: d.text for d in self.docs if d.path}
        match = resolve(root, doc.path or doc.name, doc.text, position(doc.text, location), paths)
        if not match:
            self.win.write("notice", "No definition at this position")
            return
        path, start, line, name = match
        self.history.append((doc, location))
        self.forward.clear()
        if path != (doc.path or doc.name):
            self.open_file(path)
        self.win.focus(self.current.view)
        self.win.select(self.current.view, utf16(self.current.text[:start]), utf16(name))
        self.win.write("notice", "Definition  ·  " + self.current.name + "  ·  line " + str(line))

    def navigate(self, src, dest):
        if src:
            dest.append((self.current, self.selection().start))
            doc, offset = src.pop()
            self.sync()
            self.show_document(doc)
            self.win.select(doc.view, min(offset, utf16(doc.text)))

    def find_next(self):
        self.sync()
        query = self.win.read("query")
        text = self.current.text
        s = self.selection()
        begin = position(text, s.start + s.length)
        index = text.find(query, begin)
        if index < 0:
            index = text.find(query)
        if query and index >= 0:
            self.win.select(self.current.view, utf16(text[:index]), utf16(query))
        else:
            self.win.write("notice", "No match")

    def output(self, mode):
        self.mode = mode
        self.bottom = True
        self.relayout()
        if mode == "plot":
            if self.run.figure:
                image = self.a.call(self.a.alloc("NSImage"), "initWithContentsOfFile:", P, (P,),
                                    self.a.text(self.run.figure))
                self.a.put(self.win.views["image"], "setImage:", image)
                self.a.release(image)
            else:
                self.win.write("notice", "Run a script that writes figure.png to preview it.")
            return
        text = self.logs if mode == "console" else self.ir
        self.win.write("output", text)
        self.win.select("output", utf16(text) if mode == "console" else 0)

    def message(self, message, error=False):
        self.logs = (self.logs + message + ("\n" if not message.endswith("\n") else ""))[-64000:]
        self.output("console")
        if error:
            self.win.write("status", "Error")

    def paths(self):
        result = []
        if self.current.path:
            result.append(os.path.dirname(self.current.path))
        if self.project and self.project not in result:
            result.append(self.project)
        if os.path.isdir(self.site):
            result.append(self.site)
        extra = os.environ.get("PCC_STUDIO_PACKAGE_SITE", "")
        for path in extra.split(os.pathsep):
            if os.path.isabs(path) and os.path.isdir(path) and path not in result:
                result.append(path)
        return result

    def submit(self, kind):
        if self.job:
            self.win.write("notice", "Stop the current program first.")
            return
        self.sync()
        interactive = kind == "command"
        inspect = kind == "inspect"
        code = self.win.read("command") if interactive else self.current.text
        if not code.strip():
            return
        if not interactive and self.current.path and self.current.changed():
            self.save(self.current)
        job = self.terminal if interactive else self.run
        job.start_job(code, self.paths(), console=interactive, inspect=inspect)
        self.job, self.pending = job, kind
        if interactive:
            self.win.write("command", "")
            self.message(">>> " + code)
            self.win.focus("command")
        elif inspect:
            self.ir = "Compiling " + self.current.name + "…"
            self.output("ir")
        else:
            self.logs = ""
            self.output("console")
        self.win.write("status", "Running…")
        self.a.put(self.win.views["run"], "setEnabled:", False, B)
        self.a.put(self.win.views["stop"], "setEnabled:", True, B)

    def finish(self, status, text):
        job = self.job
        self.job = None
        elapsed = int((time.monotonic()-job.start) * 1000)
        self.a.put(self.win.views["run"], "setEnabled:", True, B)
        self.a.put(self.win.views["stop"], "setEnabled:", False, B)
        if self.pending == "inspect":
            self.ir = text
            self.output("ir")
        else:
            if text:
                self.message(text)
            else:
                self.output("console")
        self.win.write("status", ("Error" if status == 1 else "Stopped" if status == 2 else "Done") +
                       "  " + str(elapsed) + " ms")
        if self.pending == "run" and self.run.figure:
            self.output("plot")
        if self.pending == "command":
            self.win.focus("command")

    def tick(self):
        now = time.monotonic()
        if now-self.last_check < 0.15:
            return
        self.last_check = now
        if now-self.last_theme > 1.0:
            self.last_theme = now
            if self.win.update_appearance():
                self.refresh_tabs()
                for doc in self.docs:
                    self.highlight(doc)
        if self.job:
            reply = self.job.poll()
            if reply is not None:
                self.finish(*reply)
        if self.current:
            view = self.win.editors[self.current.view]
            if not self.a.call(view, "hasMarkedText", B):
                self.sync()
            cursor = self.selection().start
            if cursor != self.last_location:
                self.last_location = cursor
                text = self.current.text
                prefix = text[:position(text, cursor)]
                line = prefix.count("\n") + 1
                col = len(prefix.rsplit("\n", 1)[-1]) + 1
                self.win.write("position", "Ln " + str(line) + "   Col " + str(col))
        query = self.win.read("filter").lower()
        if self.filter != query:
            self.filter = query
            self.refresh_files()

    def action(self, key):
        if key == "quit":
            self.close_requested = True
        elif key == "open" or key == "folder":
            path = self.win.choose(key == "folder")
            if path:
                if key == "folder":
                    self.open_folder(path)
                else:
                    self.open_file(path)
        elif key == "new":
            self.sync()
            self.show_document(Document("Untitled " + str(self.serial+1) + ".py", ""))
        elif key in ("save", "saveAs"):
            self.save(self.current, key == "saveAs")
        elif key == "closeTab":
            self.close_tab(self.current)
        elif key.startswith("close"):
            self.close_tab(self.docs[int(key[5:])])
        elif key.startswith("doc"):
            self.sync()
            self.show_document(self.docs[int(key[3:])])
        elif key in ("prevTab", "nextTab"):
            self.sync()
            step = -1 if key == "prevTab" else 1
            self.show_document(self.docs[(self.docs.index(self.current)+step) % len(self.docs)])
        elif key.startswith("row"):
            path, depth, folder = self.files[int(key[3:])]
            if folder:
                self.expanded.symmetric_difference_update({path})
                self.refresh_files()
            elif self.project:
                self.open_file(path)
            else:
                for doc in self.docs:
                    if (doc.path or doc.name) == path:
                        self.sync()
                        self.show_document(doc)
                        break
        elif key == "sidebar":
            self.sidebar = not self.sidebar
            self.relayout()
        elif key == "definition":
            self.jump()
        elif key == "back":
            self.navigate(self.history, self.forward)
        elif key == "forward":
            self.navigate(self.forward, self.history)
        elif key in ("run", "inspect", "command", "submit"):
            self.submit("command" if key == "submit" else key)
        elif key == "stop" and self.job:
            self.job.close()
            self.finish(2, "PCC process stopped.\n")
        elif key == "reset":
            if self.job is self.terminal:
                self.action("stop")
            self.terminal.close()
            self.logs = "PCC console ready\n"
            self.output("console")
            self.win.write("status", "Ready")
        elif key in ("console", "plot"):
            self.output(key)
        elif key == "ir":
            if not self.ir:
                self.submit("inspect")
            else:
                self.output("ir")
        elif key == "toggle":
            self.bottom = not self.bottom
            self.relayout()
        elif key in ("find", "dismiss"):
            self.query_open = key == "find"
            self.relayout()
            self.win.focus("query" if self.query_open else self.current.view)
        elif key in ("next", "query"):
            self.find_next()
        elif key == "env":
            self.message("PCC  ·  arm64\n" + self.run.engine + "\n" + "\n".join(self.paths()))

    def launch(self, arguments):
        w = self.win
        try:
            paths = []
            it = iter(arguments)
            for arg in it:
                if arg == "--project":
                    self.open_folder(next(it))
                elif arg == "--file":
                    paths.append(next(it))
                elif not arg.startswith("-") and os.path.isfile(arg):
                    paths.append(arg)
            for path in paths:
                self.open_file(path)
            if not self.current:
                has_numpy = os.path.isfile(os.path.join(self.site, "numpy", "__init__.py"))
                self.show_document(Document("Arrays.py" if has_numpy else "Hello.py", SAMPLE if has_numpy else HELLO))
            w.show(self.layout)
            w.focus(self.current.view)
            self.a.put(w.views["stop"], "setEnabled:", False, B)
            if "--check-window" in arguments:
                return self.check_window()
            while True:
                try:
                    if not w.step(self.action, self.layout, self.tick) or self.close_requested:
                        self.close_requested = False
                        if self.save_before_close():
                            break
                        self.a.put(w.window, "makeKeyAndOrderFront:", None)
                except Exception as exc:
                    self.close_requested = False
                    self.a.put(w.window, "makeKeyAndOrderFront:", None)
                    self.message(type(exc).__name__ + ": " + str(exc), True)
            return 0
        finally:
            self.terminal.close()
            self.run.close()
            w.close()

    def check_window(self):
        """Exercise AppKit's actual target and action path, then leave the event loop."""
        def click(name):
            self.a.put(self.win.views[name], "performClick:", None)
            self.win.step(self.action, self.layout, self.tick)
        first = self.current
        view = self.win.editors[first.view]
        a = self.a
        assert not a.call(view, "isGrammarCheckingEnabled", B)
        assert not a.call(view, "isAutomaticTextCompletionEnabled", B)
        assert a.get(view, "undoManager") == self.win.undo[view]
        if not first.path:
            a.call(view, "insertText:replacementRange:", None, (P, Range),
                   a.text("# edited\n"), Range(0, 0))
            a.call(view, "breakUndoCoalescing", None)
            self.sync()
            assert first.text.startswith("# edited")
        self.win.select(first.view, 3)
        click("new")
        assert self.current is not first
        assert a.get(self.win.editors[self.current.view], "undoManager") != a.get(view, "undoManager")
        click("doc0")
        assert self.current is first and self.selection().start == 3
        if not first.path:
            undo = a.get(view, "undoManager")
            assert a.call(undo, "canUndo", B)
            a.call(undo, "undo", None)
            self.sync()
            assert first.text == first.initial
        if first.text == SAMPLE:
            assert self.win.read(first.view).startswith("import numpy as np")
        click("run")
        end = time.monotonic() + 70
        while self.job and time.monotonic() < end:
            self.win.step(self.action, self.layout, self.tick)
        assert self.job is None and self.win.read("status").startswith("Done"), self.logs
        print("PCC AppKit run:", self.logs)
        for command in ("n = 41", "n + 1"):
            self.win.write("command", command)
            click("submit")
            while self.job and time.monotonic() < end:
                self.win.step(self.action, self.layout, self.tick)
        assert self.logs.endswith("42\n"), self.logs
        if first.text == SAMPLE:
            for command in ("import numpy as np", "np.arange(5) ** 2"):
                self.win.write("command", command)
                click("submit")
                while self.job and time.monotonic() < end:
                    self.win.step(self.action, self.layout, self.tick)
            assert "array([ 0,  1,  4,  9, 16])" in self.logs, self.logs
        click("new")
        self.win.write(self.current.view, "import time\ntime.sleep(30)")
        click("run")
        click("stop")
        assert self.job is None and self.win.read("status").startswith("Stopped")
        print("PCC AppKit console, tab, undo, stop and selection checks passed")
        return 0


def main(resources, arguments):
    return Studio(resources).launch(arguments)
