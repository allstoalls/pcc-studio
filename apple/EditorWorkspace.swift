import SwiftUI
import UniformTypeIdentifiers

struct EditorWorkspace: View {
    @ObservedObject var model: StudioModel
    let compact: Bool
    @Binding var finding: Bool

    private func bar(_ pane: DocumentPane, secondary: Bool) -> some View {
        let items = pane.ids.map { DocumentTab(id: $0, title: $0) }
        let canSplit = !compact && !model.example && (secondary || pane.ids.count > 1)
        let split: ((String) -> Bool)? = canSplit ? { model.move($0, second: !secondary) } : nil
        #if os(macOS)
        let detach: ((String) -> Bool)? = model.example ? nil : { model.detach($0) }
        #else
        let detach: ((String) -> Bool)? = nil
        #endif
        return DocumentStrip(scope: model.dragScope, key: secondary ? "right" : "left",
                             items: items, selection: model.example ? nil : pane.selected,
                             select: model.choose, close: model.closeTab,
                             move: { id, target in
                                 let dest = compact ? model.layout.second.ids.contains(target) : secondary
                                 return model.move(id, second: dest, onto: target)
                             }, split: split, detach: detach, dock: secondary)
            .padding(.horizontal, 8).font(.system(size: 13))
            .accessibilityLabel("Open scripts")
            .disabled(model.running)
    }

    @ViewBuilder private func column(_ pane: DocumentPane, secondary: Bool, active: Bool) -> some View {
        VStack(spacing: 0) {
            if !pane.ids.isEmpty { bar(pane, secondary: secondary) }
            if active {
                SourceEditor(model: model, finding: $finding, state: model.editor)
                    .id(ObjectIdentifier(model.editor))
            } else if let key = pane.selected, let state = model.documents[key] {
                VStack(spacing: 0) {
                    HStack {
                        Text(key).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Make active") { model.choose(key) }.disabled(model.running)
                    }.padding(.horizontal, 12).frame(height: 32)
                    NativeEditor(model: model, state: state).id(ObjectIdentifier(state))
                        .background(StudioPalette.editor)
                }
                #if os(iOS)
                .environment(\.colorScheme, .dark)
                #endif
                .background(StudioPalette.tools)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var body: some View {
        if !compact && !model.example && !model.layout.second.ids.isEmpty {
            VStack(spacing: 0) {
                HStack {
                    Label("Run targets " + model.name, systemImage: "play.circle")
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button(model.layout.stacked ? "Side by side" : "Stack vertically") {
                        model.layout.stacked.toggle()
                    }
                    Button("Join panes") { model.join() }
                }.font(.caption).padding(.horizontal, 10).padding(.top, 5).disabled(model.running)
                DocumentSplit(stacked: model.layout.stacked, fraction: $model.layout.fraction) {
                    column(model.layout.first, secondary: false, active: !model.layout.secondaryActive)
                } second: {
                    column(model.layout.second, secondary: true, active: model.layout.secondaryActive)
                }
            }
        } else {
            let pane = DocumentPane(ids: model.layout.all, selected: model.layout.selected)
            column(pane, secondary: false, active: true)
        }
    }
}

#if os(macOS)
struct DetachedEditor: View {
    @ObservedObject var model: StudioModel
    let file: String
    @ObservedObject var state: EditorState

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(file, systemImage: "doc.text").lineLimit(1)
                Spacer()
                Button("Dock in workspace") { _ = model.host?.routeWindow?("closeScene", file) }
                    .disabled(model.running)
            }.padding(12)
            NativeEditor(model: model, state: state)
        }.background(StudioPalette.editor)
    }
}
#endif

struct ScriptDrop: ViewModifier {
    @ObservedObject var model: StudioModel
    @State private var highlighted = false
    func body(content: Content) -> some View {
        content.overlay {
            if highlighted {
                RoundedRectangle(cornerRadius: 12).stroke(.tint, lineWidth: 3)
                    .padding(4).allowsHitTesting(false).accessibilityHidden(true)
            }
        }.dropDestination(for: URL.self) { urls, _ in
            guard !model.bundled, !model.running, (1...32).contains(urls.count),
                  urls.allSatisfy({ $0.isFileURL && $0.pathExtension.lowercased() == "py" }) else { return false }
            for url in urls { _ = model.receive(url) }
            return true
        } isTargeted: { highlighted = $0 && !model.running && !model.bundled }
    }
}
