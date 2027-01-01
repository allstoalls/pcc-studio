import Foundation

@main
struct ProjectCheck {
    static func main() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let code = "from helper import twice\n# twice\nprint('twice', twice(2))\nname = \"\"\"\ntwice\n\"\"\"\n"
        let library = "def twice(n):\n    return 2 * n\n"
        let one = folder.appendingPathComponent("main.py")
        let two = folder.appendingPathComponent("helper.py")
        try code.write(to: one, atomically: true, encoding: .utf8)
        try library.write(to: two, atomically: true, encoding: .utf8)
        let index = ProjectIndex(folder: folder, names: ["main.py", "helper.py"], current: "main.py", source: code)
        let hits = index.references("twice")
        precondition(hits.map(\.line) == [1, 1, 3] && hits[0].definition && hits[0].file == "helper.py")
        precondition(index.symbols == ["name", "twice"])
        precondition(!ProjectIndex.valid("other file") && ProjectIndex.valid("字数"))
        let edits = try index.renamed("twice", to: "double", selected: Set(hits.map(\.id)))
        precondition(edits["main.py"] == code.replacingOccurrences(of: "import twice", with: "import double")
            .replacingOccurrences(of: "twice(2)", with: "double(2)"))
        try "changed".write(to: two, atomically: true, encoding: .utf8)
        do { try index.apply(edits, in: folder); fatalError("stale preview") }
        catch ProjectError.conflict {}
        let intact = try String(contentsOf: one, encoding: .utf8)
        precondition(intact == code)
        try library.write(to: two, atomically: true, encoding: .utf8)
        try index.apply(edits, in: folder)
        let applied = try String(contentsOf: two, encoding: .utf8)
        precondition(applied == "def double(n):\n    return 2 * n\n")
    }
}
