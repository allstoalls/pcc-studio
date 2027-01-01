import Foundation

@main struct NavigationCheck {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).resolvingSymlinksInPath()
        let nav = ProjectNavigator(root: root)
        if CommandLine.arguments.count > 2 {
            let file = "pcc/__main__.py"
            let source = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            let word = "bootstrap_cli_sys_argv_exit"
            let offset = (source as NSString).range(of: word, options: .backwards).location
            let hits = await nav.definitions(file: file, offset: offset, overlays: [file: source])
            guard let target = hits.first, hits.count == 1 else { fatalError("No unique CLI definition") }
            let body = try String(contentsOf: root.appendingPathComponent(target.file), encoding: .utf8)
            precondition(target.file == "pcc/driver/cli_bootstrap.py")
            precondition((body as NSString).substring(with: target.range) == word)
            print("CLI definition", target.file, target.line)
            return
        }
        let fm = FileManager.default
        for path in ["pkg", "build", "projects", ".venv"] {
            try fm.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        let code = """
        from .helper import double as scale
        import pkg.helper as fn
        # scale(1)
        print("é🙂", scale(1))
        print(fn.double(2))
        class Item:
            def get(self): pass
            def run(self): return self.get()
        """
        let helper = "def double(value):\n    return value * 2\n"
        for path in ["pkg/helper.py", ".venv/skip.py", "build/ignored.py", "projects/ignored.py"] {
            try helper.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
        try fm.createSymbolicLink(at: root.appendingPathComponent("link.py"),
                                  withDestinationURL: root.appendingPathComponent("pkg/helper.py"))
        precondition(ProjectPaths.list(root) == ["pkg/helper.py"])
        precondition(ProjectPaths.resolve("link.py", in: root) == nil)
        precondition(ProjectPaths.resolve("../escape.py", in: root) == nil)
        let file = "pkg/main.py"
        for needle in ["scale(1))", "double(2)", "self.get"] {
            let index = (code as NSString).range(of: needle).location + (needle == "self.get" ? 5 : 0)
            let matches = await nav.definitions(file: file, offset: index, overlays: [file: code])
            precondition(matches.count == 1 && matches.first?.file == (needle == "self.get" ? file : "pkg/helper.py"),
                         "Missed \(needle): \(matches)")
        }
        let index = (code as NSString).range(of: "scale(1))").location
        let live = await nav.definitions(file: file, offset: index, overlays: [file: code, "pkg/helper.py": "\n" + helper])
        precondition(live.first?.line == 2)
        let comment = await nav.definitions(file: file, offset: (code as NSString).range(of: "# scale").location + 2,
                                            overlays: [file: code])
        precondition(comment.isEmpty)
    }
}
