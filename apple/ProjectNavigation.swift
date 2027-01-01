import Foundation

struct ProjectLocation: Identifiable, Equatable {
    let file: String
    let line: Int
    let range: NSRange
    var id: String { file + ":" + String(range.location) }
}

enum ProjectPaths {
    static let ignored: Set<String> = [
        "build", "dist", "projects", "build_owned", "node_modules", "__pycache__",
        "venv", "site-packages", "target", "output", "DerivedData"
    ]

    static func allowed(_ file: String) -> Bool {
        let parts = file.components(separatedBy: "/")
        return parts.count <= 48 && (file.hasSuffix(".py") || file.hasSuffix(".pyi"))
            && parts.allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") && !ignored.contains($0) }
    }

    static func resolve(_ file: String, in root: URL) -> URL? {
        guard allowed(file) else { return nil }
        let url = root.appendingPathComponent(file)
        guard url.resolvingSymlinksInPath().standardizedFileURL.path == url.standardizedFileURL.path,
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, (info.fileSize ?? Int.max) <= 4 * 1024 * 1024 else { return nil }
        return url
    }

    static func list(_ root: URL) -> [String] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]
        var result = [String]()
        func visit(_ directory: URL, _ prefix: String, _ depth: Int) {
            guard !Task.isCancelled, depth < 48,
                  let children = try? FileManager.default.contentsOfDirectory(at: directory,
                    includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return }
            for child in children {
                if Task.isCancelled { return }
                let name = child.lastPathComponent
                guard !ignored.contains(name),
                      let info = try? child.resourceValues(forKeys: Set(keys)), info.isSymbolicLink != true
                else { continue }
                if info.isDirectory == true { visit(child, prefix + name + "/", depth + 1) }
                else if info.isRegularFile == true && (name.hasSuffix(".py") || name.hasSuffix(".pyi")) {
                    result.append(prefix + name)
                }
            }
        }
        visit(root, "", 0)
        return result.sorted()
    }

    static func module(_ module: String, from file: String, in root: URL) -> String? {
        let dots = module.prefix(while: { $0 == "." }).count
        let prefix: [String]
        if dots > 0 {
            var parts = file.components(separatedBy: "/")
            guard dots < parts.count else { return nil }
            parts.removeLast(dots)
            prefix = [parts.joined(separator: "/") + "/"]
        } else { prefix = ["", "src/"] }
        let path = module.dropFirst(dots).replacingOccurrences(of: ".", with: "/")
        for base in prefix {
            for suffix in [".py", "/__init__.py", ".pyi", "/__init__.pyi"] {
                let candidate = base + path + suffix
                if resolve(candidate, in: root) != nil { return candidate }
            }
        }
        return nil
    }
}

// Parse only the active module and its explicitly referenced dependencies.
// Store UTF-16 ranges in the same coordinate system as the native editor.
private struct NavigationFile {
    struct Declaration {
        let scope: [String]
        let point: ProjectLocation
    }
    struct Binding {
        let scope: [String]
        let module: String
        let original: String?
        let line: Int
    }
    let name: String
    let text: String
    var declarations = [String: [Declaration]]()
    var imports = [String: [Binding]]()
    var scopes = [Int: [String]]()
    private static let linePattern = try! NSRegularExpression(pattern:
        #"^(\s*)(?:(?:async\s+)?(def|class)\s+([\p{L}_][\p{L}\p{N}_]*)|([\p{L}_][\p{L}\p{N}_]*)\s*(?:\:[^=]+)?=(?!=)|(?:from\s+([\w.]+)\s+)?import\s+(.+))"#)
    private static let blank = try! NSRegularExpression(pattern:
        #"(?s)#[^\n]*|"""(?:\\.|(?!""").)*+"""|'''(?:\\.|(?!''').)*+'''|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'"#)
    private static let word = try! NSRegularExpression(pattern: #"[\p{L}_][\p{L}\p{M}\p{N}_]*"#)
    private var masked: NSString = ""

    init(_ file: String, _ source: String) {
        name = file
        text = source
        let clean = NSMutableString(string: source)
        Self.blank.enumerateMatches(in: source, range: NSRange(location: 0, length: clean.length)) { match, _, _ in
            guard let range = match?.range else { return }
            let spaces = clean.substring(with: range).utf16.map { $0 == 10 || $0 == 13 ? $0 : UInt16(32) }
            clean.replaceCharacters(in: range, with: String(decoding: spaces, as: UTF16.self))
        }
        masked = clean
        var stack = [(indent: Int, name: String)]()
        var start = 0, line = 0
        var multiline: String?
        while start < clean.length {
            if Task.isCancelled { return }
            let span = clean.lineRange(for: NSRange(location: start, length: 0))
            start = NSMaxRange(span)
            line += 1
            let contents = clean.substring(with: span)
            let stripped = contents.trimmingCharacters(in: .whitespacesAndNewlines)
            if stripped.isEmpty { continue }
            let indent = contents.prefix(while: { $0.isWhitespace }).count
            while let top = stack.last, top.indent >= indent { stack.removeLast() }
            let scope = stack.map(\.name)
            scopes[line] = scope
            var declaration = stripped
            if let pending = multiline {
                declaration = pending + " " + stripped
                multiline = nil
            }
            if declaration.hasPrefix("from "), declaration.contains("("), !declaration.contains(")") {
                multiline = declaration
                continue
            }
            let raw = declaration as NSString
            guard let hit = Self.linePattern.firstMatch(in: declaration, range: NSRange(location: 0, length: raw.length))
            else { continue }
            func field(_ index: Int) -> String? {
                let r = hit.range(at: index)
                return r.location == NSNotFound ? nil : raw.substring(with: r)
            }
            if let symbol = field(3) ?? field(4) {
                let token = hit.range(at: field(3) == nil ? 4 : 3)
                let range = NSRange(location: span.location + indent + token.location, length: token.length)
                let point = ProjectLocation(file: file, line: line, range: range)
                declarations[symbol, default: []].append(Declaration(scope: scope, point: point))
                if field(3) != nil { stack.append((indent, symbol)) }
            } else if let entries = field(6) {
                let module = field(5)
                for item in entries.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "").split(separator: ",") {
                    let parts = item.split(whereSeparator: \.isWhitespace).map(String.init)
                    guard let symbol = parts.first else { continue }
                    let alias = parts.count == 3 && parts[1] == "as" ? parts[2] : symbol
                    imports[alias, default: []].append(Binding(scope: scope, module: module ?? symbol,
                                                               original: module == nil ? nil : symbol, line: line))
                }
            }
        }
    }

    func at(_ offset: Int) -> (String, String, Int)? {
        guard offset >= 0, offset <= masked.length else { return nil }
        let span = masked.lineRange(for: NSRange(location: offset, length: 0))
        let row = masked.substring(with: span)
        let local = offset - span.location
        let matches = Self.word.matches(in: row, range: NSRange(location: 0, length: span.length))
        guard let word = matches.first(where: { $0.range.location <= local && local <= NSMaxRange($0.range) })
        else { return nil }
        let prefix = (row as NSString).substring(to: word.range.location)
        let qualifier = String(prefix.reversed().prefix(while: { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }).reversed())
        let line = masked.substring(to: span.location).reduce(1) { $1.isNewline ? $0 + 1 : $0 }
        return ((row as NSString).substring(with: word.range),
                qualifier.hasSuffix(".") ? String(qualifier.dropLast()) : "", line)
    }
}

actor ProjectNavigator {
    private struct Entry {
        let stamp: Date?
        let size: Int?
        let parsed: NavigationFile
    }
    private var cache = [URL: Entry]()
    private var order = [URL]()
    private let root: URL
    init(root: URL) { self.root = root }

    private func parse(_ file: String, overlays: [String: String]) -> NavigationFile? {
        let url = root.appendingPathComponent(file)
        if let text = overlays[file] {
            if let saved = cache[url], saved.parsed.text == text { return saved.parsed }
            return remember(url, text, file, nil, nil)
        }
        guard let path = ProjectPaths.resolve(file, in: root),
              let info = try? path.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else { return nil }
        if let saved = cache[url], saved.stamp == info.contentModificationDate, saved.size == info.fileSize {
            return saved.parsed
        }
        guard let text = try? String(contentsOf: path, encoding: .utf8) else { return nil }
        return remember(url, text, file, info.contentModificationDate, info.fileSize)
    }

    private func remember(_ url: URL, _ text: String, _ file: String, _ stamp: Date?, _ size: Int?) -> NavigationFile {
        let parsed = NavigationFile(file, text)
        if !Task.isCancelled {
            order.removeAll { $0 == url }
            order.append(url)
            cache[url] = Entry(stamp: stamp, size: size, parsed: parsed)
            if order.count > 12 { cache.removeValue(forKey: order.removeFirst()) }
        }
        return parsed
    }

    func definitions(file: String, offset: Int, overlays: [String: String]) -> [ProjectLocation] {
        guard let from = parse(file, overlays: overlays), let (name, prefix, line) = from.at(offset) else { return [] }
        let scope = from.scopes[line] ?? []
        let local = (from.declarations[name] ?? []).filter { scope.starts(with: $0.scope) }
        let qualifier = prefix.isEmpty ? name : prefix
        let binding = from.imports[qualifier]?.last { $0.line <= line && scope.starts(with: $0.scope) }
        if prefix == "self" || prefix == "cls" {
            return local.filter { !$0.scope.isEmpty && $0.scope.count == max(1, scope.count - 1) }.map(\.point)
        }
        if prefix.isEmpty, let depth = local.map({ $0.scope.count }).max(), depth >= (binding?.scope.count ?? 0) {
            let matches = local.filter { $0.scope.count == depth }.map(\.point)
            if !matches.isEmpty { return matches }
        }
        if !prefix.isEmpty && binding == nil {
            return (from.declarations[name] ?? []).filter { $0.scope == [prefix] }.map(\.point)
        }
        guard let binding else { return [] }
        let imported = binding.original
        let base = binding.module
        let extra = base.hasSuffix(".") ? "" : "."
        if let symbol = imported,
           let child = ProjectPaths.module(base + extra + symbol, from: file, in: root) {
            if prefix.isEmpty { return [ProjectLocation(file: child, line: 1, range: .init(location: 0, length: 0))] }
            return resolve(name, in: child, overlays: overlays, depth: 0)
        }
        guard let target = ProjectPaths.module(base, from: file, in: root) else { return [] }
        if prefix.isEmpty && imported == nil {
            return [ProjectLocation(file: target, line: 1, range: .init(location: 0, length: 0))]
        }
        if !prefix.isEmpty, let imported, let type = parse(target, overlays: overlays) {
            return (type.declarations[name] ?? []).filter { $0.scope == [imported] }.map(\.point)
        }
        return resolve(imported ?? name, in: target, overlays: overlays, depth: 0)
    }

    private func resolve(_ name: String, in file: String, overlays: [String: String], depth: Int) -> [ProjectLocation] {
        guard depth < 8, !Task.isCancelled, let target = parse(file, overlays: overlays) else { return [] }
        let hits = (target.declarations[name] ?? []).filter { $0.scope.isEmpty }.map(\.point)
        if !hits.isEmpty { return hits }
        if let alias = target.imports[name]?.last, let original = alias.original,
           let next = ProjectPaths.module(alias.module, from: file, in: root) {
            return resolve(original, in: next, overlays: overlays, depth: depth + 1)
        }
        return []
    }
}
