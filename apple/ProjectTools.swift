import SwiftUI
import UniformTypeIdentifiers

struct ProjectTools: View {
    @ObservedObject var model: StudioModel
    @Environment(\.dismiss) private var dismiss
    @State var query: String
    @State private var replacement = ""
    @State private var selected = Set<String>()
    @State private var ready = false
    @State private var confirm = false
    @State private var error: String?

    private var matches: [SymbolHit] { model.index.references(query) }
    private var renameEnabled: Bool {
        !model.example && !model.running && !selected.isEmpty && ProjectIndex.valid(replacement)
            && !PythonText.words.contains(replacement)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Project symbols").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField("Function, class or variable", text: $query).textFieldStyle(.roundedBorder)
            if !ready { ProgressView() }
            else if matches.isEmpty {
                List(model.index.symbols.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) },
                     id: \.self) { name in
                    Button(name) { query = name }.buttonStyle(.plain)
                }
            } else {
                HStack {
                    Text("\(matches.count) matches").font(.headline)
                    Spacer()
                    Button("Select all") { selected = Set(matches.map(\.id)) }
                    Button("Clear") { selected.removeAll() }
                }
                List(matches) { hit in
                    HStack {
                        if !model.example {
                            Button {
                                if !selected.insert(hit.id).inserted { selected.remove(hit.id) }
                            } label: {
                                Image(systemName: selected.contains(hit.id) ? "checkmark.square.fill" : "square")
                            }.accessibilityLabel("Include in rename")
                        }
                        Button {
                            if hit.file != model.name { model.choose(hit.file) }
                            if model.name == hit.file { model.jumpLine = hit.line; dismiss() }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(hit.file + " · " + String(hit.line) + (hit.definition ? "   Definition" : ""))
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(hit.preview).font(.body.monospaced()).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                    }.buttonStyle(.plain)
                }
                if !model.example {
                    HStack {
                        TextField("New identifier", text: $replacement).textFieldStyle(.roundedBorder)
                        Button("Rename \(selected.count)") { confirm = true }.disabled(!renameEnabled)
                    }
                    Text("Matches use spelling. Check for unrelated names in other scopes before renaming.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !model.index.omitted.isEmpty {
                Text("Index limit reached for " + model.index.omitted.joined(separator: ", "))
                    .foregroundStyle(.orange).font(.caption)
            }
            if let error { Text(error).foregroundStyle(.red) }
        }.padding(20)
        #if os(macOS)
        .frame(minWidth: 530, minHeight: 440)
        #endif
        .task { await model.searchProject(); ready = true }
        .onChange(of: query) { _, _ in selected.removeAll(); error = nil }
        .confirmationDialog("Rename \(selected.count) occurrences of \(query) to \(replacement)?",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button("Apply changes") {
                do {
                    let edits = try model.index.renamed(query, to: replacement, selected: selected)
                    try model.applyRename(edits)
                    dismiss()
                } catch { self.error = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct RuntimeTools: View {
    @ObservedObject var model: StudioModel
    @Environment(\.dismiss) private var dismiss
    @State private var install = false
    @State private var requested = false
    @State private var issue: String?
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Python environment").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding()
            Form {
                Section("Local PCC engine") {
                    LabeledContent("Target", value: (model.runtimeModules.first ?? "arm64") + " · arm64")
                    Picker("Run time limit", selection: $model.runLimit) {
                        ForEach([5, 15, 30, 60, 120, 300], id: \.self) { seconds in
                            Text("\(seconds) seconds").tag(seconds)
                        }
                    }
                    #if os(macOS)
                    Text("Run uses a separate process. Console and Debug stop at a Python trace event.")
                    #else
                    Text("Stop and time limits take effect at the next Python trace event.")
                    #endif
                }
                Section("Local modules") {
                    Toggle("Use installed modules", isOn: Binding(get: { model.librariesEnabled },
                                                                   set: model.enableLibraries))
                    ForEach(model.libraries, id: \.self) { Text($0).font(.body.monospaced()) }
                    Button("Install a Python file…") { install = true }
                    Text("Install trusted .py files only. Changes reset the console. Modules share the app’s file permissions.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let issue { Text(issue).foregroundStyle(.red) }
                }.disabled(model.running || model.inspecting)
                Section("Loaded modules") {
                    Text(model.runtimeModules.dropFirst().joined(separator: "  ·  "))
                        .font(.caption.monospaced()).textSelection(.enabled)
                }
            }.formStyle(.grouped)
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 470)
        #endif
        .onChange(of: model.inspecting, initial: true) { _, busy in
            if !busy && !requested {
                requested = true
                model.inspect(5)
            }
        }
        .fileImporter(isPresented: $install, allowedContentTypes: [.sourceCode, .plainText]) { result in
            do { try model.installModule(result.get()); issue = nil }
            catch { issue = error.localizedDescription }
        }
    }
}

struct DebugPanel: View {
    @ObservedObject var model: StudioModel
    let line: Int
    @State private var name = ""
    var body: some View {
        let rows = model.variables.components(separatedBy: "\n")
        let locals = rows.filter { !$0.hasPrefix("↳ ") && !$0.isEmpty }
        let stack = rows.filter { $0.hasPrefix("↳ ") }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Paused at \(line)").fontWeight(.semibold)
                TextField("Watch variable", text: $name).textFieldStyle(.roundedBorder)
                Button("Watch") {
                    if !model.watches.contains(name) { model.watches.append(name) }
                    name = ""
                }.disabled(!ProjectIndex.valid(name))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(model.watches, id: \.self) { watch in
                        HStack {
                            Button { model.watches.removeAll { $0 == watch } } label: {
                                Image(systemName: "xmark.circle")
                            }.buttonStyle(.plain).accessibilityLabel("Remove watch")
                            Text(locals.first { $0.hasPrefix(watch + " = ") } ?? watch + " · out of scope")
                                .foregroundStyle(.orange)
                        }
                    }
                    Text(stack.joined(separator: "   ")).foregroundStyle(.secondary)
                    Text(locals.joined(separator: "\n")).textSelection(.enabled)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 96).font(.system(size: 12, design: .monospaced))
        }.padding(10).background(.yellow.opacity(0.12))
    }
}
