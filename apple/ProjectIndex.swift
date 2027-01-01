import Foundation

struct SymbolHit: Identifiable {
    let file, name, preview: String
    let line: Int
    let range: NSRange
    let definition: Bool
    var id: String { file + "@" + String(range.location) }
}

// A lexical index. The edit preview is explicit about shadowed names.
// Ranges use UTF-16 so the native text views and replacement engine agree.
struct ProjectIndex {
    private static let tokens = try! NSRegularExpression(pattern:
        #"(?s)#[^\n]*|(?i:\b[frbu]{1,2})?(?:"""(?:\\.|(?!""").)*+"""|'''(?:\\.|(?!''').)*+'''|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')|([\p{L}_][\p{L}\p{M}\p{N}_]*)"#)
    private static let identifier = try! NSRegularExpression(pattern: #"^[\p{L}_][\p{L}\p{M}\p{N}_]*$"#)
    private(set) var files = [String: String]()
    private var hits = [String: [SymbolHit]]()
    private(set) var symbols = [String]()
    private(set) var omitted = [String]()

    static func valid(_ name: String) -> Bool {
        !name.isEmpty && identifier.firstMatch(in: name, range: NSRange(location: 0, length: name.utf16.count))?.range.length == name.utf16.count
    }

    init() {}

    init(folder: URL, names: [String], current: String, source: String) {
        var size = source.utf8.count
        insert(current, source)
        for file in names where file != current {
            if Task.isCancelled { return }
            let url = folder.appendingPathComponent(file)
            guard let properties = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  properties.isRegularFile == true, properties.isSymbolicLink != true,
                  let bytes = properties.fileSize, bytes <= 1048576, size + bytes <= 4194304,
                  let contents = try? String(contentsOf: url, encoding: .utf8) else {
                omitted.append(file)
                continue
            }
            size += bytes
            insert(file, contents)
        }
        symbols = hits.keys.filter { hits[$0]?.contains(where: \.definition) == true }.sorted()
    }

    private mutating func insert(_ file: String, _ text: String) {
        files[file] = text
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        var number = 1, begin = 0
        var end = NSMaxRange(ns.lineRange(for: NSRange(location: 0, length: 0)))
        var count = 0
        Self.tokens.enumerateMatches(in: text, range: range) { match, _, stop in
            guard let match, match.range(at: 1).location != NSNotFound else { return }
            if Task.isCancelled || count >= 40000 {
                omitted.append(file)
                stop.pointee = true
                return
            }
            count += 1
            let token = match.range(at: 1)
            while token.location >= end && end < ns.length {
                number += 1
                begin = end
                end = NSMaxRange(ns.lineRange(for: NSRange(location: end, length: 0)))
            }
            let word = ns.substring(with: token)
            let start = max(begin, token.location - 60)
            let before = ns.substring(with: NSRange(location: start, length: token.location - start))
                .trimmingCharacters(in: .whitespaces)
            let after = ns.substring(with: NSRange(location: NSMaxRange(token), length: min(60, end - NSMaxRange(token))))
                .trimmingCharacters(in: .whitespaces)
            let definition = ["def", "async def", "class"].contains(before)
                || (before.isEmpty && after.hasPrefix("=") && !after.hasPrefix("=="))
            let preview = ns.substring(with: NSRange(location: begin, length: min(140, end - begin)))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            hits[word, default: []].append(SymbolHit(file: file, name: word, preview: preview,
                                                    line: number, range: token, definition: definition))
        }
    }

    func references(_ name: String) -> [SymbolHit] {
        (hits[name] ?? []).sorted {
            if $0.definition != $1.definition { return $0.definition }
            if $0.file != $1.file { return $0.file < $1.file }
            return $0.range.location < $1.range.location
        }
    }

    func renamed(_ name: String, to replacement: String, selected: Set<String>) throws -> [String: String] {
        guard Self.valid(replacement), hits[replacement] == nil, !selected.isEmpty else {
            throw ProjectError.invalidName
        }
        var updates = [String: String]()
        let matches = references(name).filter { selected.contains($0.id) }
        for (file, locations) in Dictionary(grouping: matches, by: \.file) {
            guard let original = files[file], !omitted.contains(file) else { throw ProjectError.conflict }
            let result = NSMutableString(string: original)
            for hit in locations.sorted(by: { $0.range.location > $1.range.location }) {
                result.replaceCharacters(in: hit.range, with: replacement)
            }
            guard (result as String).utf8.count <= 1048576 else { throw ProjectError.conflict }
            updates[file] = result as String
        }
        return updates
    }

    // Never publish a stale preview over an edit in another program.
    func apply(_ updates: [String: String], in folder: URL) throws {
        var written = [String]()
        func verify(_ file: String) throws -> URL {
            guard let original = files[file], file == (file as NSString).lastPathComponent else {
                throw ProjectError.conflict
            }
            let url = folder.appendingPathComponent(file)
            let info = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            guard info.isSymbolicLink != true, info.isRegularFile == true,
                  try Data(contentsOf: url) == Data(original.utf8) else { throw ProjectError.conflict }
            return url
        }
        for file in updates.keys { _ = try verify(file) }
        do {
            for (file, value) in updates {
                try value.write(to: verify(file), atomically: true, encoding: .utf8)
                written.append(file)
            }
        } catch {
            var recovered = true
            for file in written.reversed() {
                let url = folder.appendingPathComponent(file)
                do {
                    guard try Data(contentsOf: url) == Data(updates[file]!.utf8) else { throw ProjectError.conflict }
                    try files[file]!.write(to: url, atomically: true, encoding: .utf8)
                } catch { recovered = false }
            }
            if !recovered { throw ProjectError.recovery }
            throw error
        }
    }
}

enum ProjectError: LocalizedError {
    case conflict, recovery, invalidName
    var errorDescription: String? {
        switch self {
        case .conflict: return "The project changed or a file is too large. Refresh and review the edits."
        case .recovery: return "Some files changed during rename. Check the affected files before continuing."
        case .invalidName: return "Choose a new identifier that is unused in this project."
        }
    }
}
