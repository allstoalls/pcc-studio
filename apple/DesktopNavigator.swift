import SwiftUI

enum StudioPalette {
    #if os(macOS)
    static let console = Color(nsColor: .controlBackgroundColor)
    static let editor = Color(nsColor: .textBackgroundColor)
    static let tools = Color(nsColor: .windowBackgroundColor)
    #else
    static let console = Color(uiColor: .secondarySystemBackground)
    static let editor = Color(red: 0.085, green: 0.102, blue: 0.165)
    static let tools = Color(red: 0.12, green: 0.14, blue: 0.22)
    #endif
}

struct DocumentMenu: View {
    @ObservedObject var model: StudioModel
    @Binding var importing: Bool
    var dismissBrowser: () -> Void = {}

    var body: some View {
        Menu {
            Button("New Script", systemImage: "doc.badge.plus") { dismissBrowser(); model.add() }.keyboardShortcut("n")
            Divider()
            Button("Open File…", systemImage: "doc") { dismissBrowser(); model.showFilePicker = true }
            Button("Open Folder…", systemImage: "folder") { dismissBrowser(); model.showProjectPicker = true }
            Divider()
            Button("Import Copy…", systemImage: "square.and.arrow.down") { dismissBrowser(); importing = true }
        } label: {
            Image(systemName: "plus").frame(minWidth: 22, minHeight: 24).contentShape(Rectangle())
        }
        #if os(macOS)
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        #endif
        .help("New script, open file or folder").accessibilityLabel("New or open").disabled(model.running)
    }
}

#if os(macOS)
struct DesktopNavigator: View {
    @ObservedObject var model: StudioModel
    @Binding var filter: String
    @Binding var importing: Bool
    @Binding var environment: Bool

    private func matches(_ name: String) -> Bool {
        filter.isEmpty || name.localizedCaseInsensitiveContains(filter)
    }

    private func entry(_ title: String, _ icon: String, _ active: Bool,
                       _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(active ? Color.accentColor : .secondary)
                    .frame(width: 17)
                Text(title).fontWeight(active ? .medium : .regular).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }.padding(.horizontal, 9).frame(height: 28).contentShape(Rectangle())
                .background(active ? Color.accentColor.opacity(0.13) : .clear,
                            in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : []).disabled(model.running)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Button { model.showProjectPicker = true } label: {
                    Label(model.projectRoot?.lastPathComponent ?? "Workspace", systemImage: "folder")
                        .fontWeight(.semibold).lineLimit(1)
                }.buttonStyle(.plain).help("Open Folder… (⌘⇧O)").accessibilityLabel("Open Folder")
                Spacer()
                if model.loadingFiles { ProgressView().controlSize(.small) }
                DocumentMenu(model: model, importing: $importing)
            }.padding(.horizontal, 15).frame(height: 46)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filter files", text: $filter).textFieldStyle(.plain)
                if !filter.isEmpty {
                    Button { filter = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Clear filter")
                }
            }.padding(.horizontal, 8).frame(height: 26)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                .padding(.horizontal, 10).padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    if let root = model.projectRoot {
                        ProjectBrowser(model: model, filter: filter).id(root)
                    } else {
                        entry("Open Folder…", "folder.badge.plus", false) { model.showProjectPicker = true }
                        entry("Open File…", "doc", false) { model.showFilePicker = true }
                        ForEach(model.files.filter(matches), id: \.self) { file in
                            entry(file, "doc.text", !model.example && model.name == file) { model.choose(file) }
                        }
                        if model.files.isEmpty && filter.isEmpty {
                            entry("New script", "doc.badge.plus", false) { model.add() }
                        }
                        entry("Import Copy…", "square.and.arrow.down", false) { importing = true }
                        Text("Examples").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary).padding(.leading, 9).padding(.top, 16).padding(.bottom, 4)
                        ForEach(Example.all.filter { matches($0.name) }) { item in
                            entry(item.name, item.symbol, model.example && model.name == item.name + ".py") {
                                model.show(item)
                            }
                        }
                    }
                }.padding(.horizontal, 7)
            }
            Divider()
            Button { environment = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "cpu")
                    Text("Environment")
                    Spacer()
                    Text("arm64").font(.caption.monospaced()).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                }.padding(.horizontal, 14).frame(height: 38).contentShape(Rectangle())
            }.buttonStyle(.plain).keyboardShortcut(",").disabled(model.running)
        }.font(.system(size: 13)).background(.regularMaterial)
    }
}
#endif
