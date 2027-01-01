import SwiftUI

struct ProjectTree {
    struct Row: Identifiable {
        let id: String
        let label: String
        let folder: Bool
        let depth: Int
    }

    private var children = [String: [Row]]()

    init(_ paths: [String]) {
        var known = Set<String>()
        for file in paths {
            if Task.isCancelled { break }
            let parts = file.split(separator: "/")
            var parent = ""
            for (depth, part) in parts.enumerated() {
                let path = parent.isEmpty ? String(part) : parent + "/" + part
                if known.insert(path).inserted {
                    children[parent, default: []].append(Row(id: path, label: String(part),
                        folder: depth < parts.count - 1, depth: depth))
                }
                parent = path
            }
        }
        for key in Array(children.keys) {
            children[key]?.sort { $0.folder == $1.folder ? $0.label < $1.label : $0.folder }
        }
    }

    func visible(_ expanded: Set<String>) -> [Row] {
        var rows = [Row]()
        func append(_ parent: String) {
            for row in children[parent] ?? [] {
                rows.append(row)
                if row.folder && expanded.contains(row.id) { append(row.id) }
            }
        }
        append("")
        return rows
    }
}

struct ProjectBrowser: View {
    @ObservedObject var model: StudioModel
    let filter: String
    var selected: () -> Void = {}
    @State private var expanded = Set<String>()

    private var rows: [ProjectTree.Row] {
        if filter.isEmpty { return model.tree.visible(expanded) }
        return model.files.lazy.filter { $0.localizedCaseInsensitiveContains(filter) }.prefix(100)
            .map { ProjectTree.Row(id: $0, label: $0, folder: false, depth: 0) }
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 1) {
            ForEach(rows) { row in
                let active = row.id == model.name && !model.example
                Button {
                    if row.folder {
                        if !expanded.insert(row.id).inserted { expanded.remove(row.id) }
                    } else { model.choose(row.id); selected() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: row.folder ? (expanded.contains(row.id) ? "chevron.down" : "chevron.right") : "doc.text")
                            .font(.system(size: row.folder ? 10 : 12)).frame(width: 14).foregroundStyle(.secondary)
                        if row.folder { Image(systemName: "folder").foregroundStyle(.tint) }
                        Text(row.label).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                    }.padding(.leading, 5 + CGFloat(min(6, row.depth)) * 11)
                        .padding(.trailing, 6).frame(minHeight: 27).contentShape(Rectangle())
                        .background(active ? Color.accentColor.opacity(0.15) : .clear,
                                    in: RoundedRectangle(cornerRadius: 5))
                }.buttonStyle(.plain).help(row.id).disabled(model.running && !row.folder)
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .accessibilityIdentifier("project." + row.id)
            }
        }.onChange(of: model.name, initial: true) { _, name in
            let parts = name.split(separator: "/")
            for length in 1..<max(1, parts.count) { expanded.insert(parts.prefix(length).joined(separator: "/")) }
        }
    }
}
