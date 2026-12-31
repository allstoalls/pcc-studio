import SwiftUI
import UniformTypeIdentifiers

struct StudioView: View {
    @ObservedObject var model: StudioModel
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @State private var drawer = false
    @State private var sidebar = true
    @State private var importing = false
    @State private var exporting = false
    @State private var consoleOpen = true
    @State private var filter = ""
    @State private var compactConsole = false
    @FocusState private var prompt: Bool
    @State private var find = false
    static let accent = Color(red: 0.30, green: 0.28, blue: 0.89)
    private let accent = StudioView.accent
    private let navy = Color(red: 0.069, green: 0.087, blue: 0.147)

    private func icon(_ name: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 15, weight: .medium))
                .frame(width: 32, height: 34).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).help(title)
    }

    private func sideLink(_ symbol: String, _ name: String, active: Bool = false,
                          action: @escaping () -> Void) -> some View {
        Button(action: { drawer = false; action() }) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 19)
                    .foregroundStyle(active ? .white : Color(red: 0.65, green: 0.69, blue: 0.83))
                Text(name).font(.system(size: 14, weight: active ? .semibold : .regular))
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
            }.padding(.horizontal, 12).frame(height: 39).contentShape(Rectangle())
                .background(active ? accent : .clear, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).foregroundStyle(.white.opacity(active ? 1 : 0.88)).disabled(model.running)
    }

    private func section(_ name: String) -> some View {
        Text(name).font(.system(size: 10, weight: .bold)).tracking(1.4)
            .foregroundStyle(.white.opacity(0.56)).padding(.horizontal, 11)
    }

    private var navigator: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11).fill(LinearGradient(
                        colors: [.indigo, Color(red: 0.42, green: 0.31, blue: 1)],
                        startPoint: .bottomLeading, endPoint: .topTrailing))
                    Image(systemName: "square.3.layers.3d").font(.system(size: 22, weight: .medium))
                }.frame(width: 37, height: 37)
                Text("PCC Studio").font(.system(size: 19, weight: .bold, design: .rounded))
                Spacer()
                if drawer { icon("xmark", "Close navigator") { drawer = false } }
            }.padding(.horizontal, 8).padding(.vertical, 9)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                TextField("Filter files", text: $filter).textFieldStyle(.plain).font(.system(size: 14))
                if !filter.isEmpty { icon("xmark.circle.fill", "Clear filter") { filter = "" } }
            }.padding(.horizontal, 11).frame(height: 36)
                .background(.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 9))
                .padding(.bottom, 5)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        section("WORKSPACE")
                        Spacer()
                        icon("plus", "New script") { drawer = false; model.add() }
                            .disabled(model.running).keyboardShortcut("n")
                    }
                    ForEach(model.files.filter { filter.isEmpty || $0.localizedCaseInsensitiveContains(filter) }, id: \.self) { file in
                        sideLink("doc.text", file, active: !model.example && file == model.name) { model.choose(file) }
                    }
                    if model.files.isEmpty {
                        sideLink("square.and.pencil", "New script") { model.add() }
                    }
                    sideLink("square.and.arrow.down", "Import file") { importing = true }
                    Divider().overlay(.white.opacity(0.1)).padding(.vertical, 15)
                    section("EXAMPLES").padding(.bottom, 8)
                    ForEach(Example.all.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }) { item in
                        sideLink(item.symbol, item.name, active: model.example && model.name == item.name + ".py") {
                            model.show(item)
                            compactConsole = false
                        }
                    }
                }
            }
            HStack(spacing: 11) {
                Image(systemName: "cpu").font(.title3)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Local engine").font(.system(size: 13, weight: .semibold))
                    Text("PCC  ·  arm64").font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.58))
                }
                Spacer()
                Circle().fill(model.running ? .orange : .mint).frame(width: 8, height: 8)
            }.padding(13).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        }.padding(14).background(navy).foregroundStyle(.white).environment(\.colorScheme, .dark)
    }

    private func segment(_ icon: String, _ title: String, _ active: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 11).frame(height: 30).foregroundStyle(active ? .primary : .secondary)
                .background(active ? (scheme == .dark ? Color.gray.opacity(0.4) : .white) : .clear,
                            in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).accessibilityLabel(title)
    }

    private func modes(_ compact: Bool) -> some View {
        HStack(spacing: 2) {
            segment("rectangle.on.rectangle", "Preview", !compactConsole && !model.showingSource) {
                prompt = false
                model.showingSource = false
                compactConsole = false
            }
            segment("chevron.left.forwardslash.chevron.right", "Code", !compactConsole && model.showingSource) {
                prompt = false
                model.showingSource = true
                compactConsole = false
            }
            if compact {
                segment("terminal", "Console", compactConsole) { compactConsole = true }
            }
        }.padding(3).background(.secondary.opacity(0.105), in: RoundedRectangle(cornerRadius: 10))
    }

    private func run(_ compact: Bool) {
        prompt = false
        if model.running { model.stop(); return }
        if compact { compactConsole = false; model.showingSource = false }
        else { consoleOpen = true }
        model.submit()
    }

    private func toolbar(_ compact: Bool) -> some View {
        HStack(spacing: compact ? 5 : 13) {
            if !model.bundled {
                icon("sidebar.left", "Toggle navigator") {
                    if compact { drawer.toggle() } else { sidebar.toggle() }
                }.keyboardShortcut("0")
            }
            Text(model.bundled ? "Preview" : model.name).font(.system(size: 15, weight: .semibold))
                .lineLimit(1).truncationMode(.middle)
            if model.lastSource != nil && model.source != model.lastSource {
                Circle().fill(.orange).frame(width: 7, height: 7).help("Source changed since last run")
            }
            Spacer()
            if !compact && !model.bundled { modes(false); Spacer() }
            if !model.bundled {
                if model.pausedLine != nil {
                    icon("playpause.fill", "Continue") { model.resume(false) }
                    icon("arrow.down.to.line", "Step") { model.resume(true) }
                } else if !model.running {
                    icon("ladybug", "Debug") {
                        consoleOpen = true
                        compactConsole = false
                        model.submit(3)
                    }.keyboardShortcut("d", modifiers: [.command, .shift])
                }
                icon("square.and.arrow.up", "Export Python file") { exporting = true }
            }
            Button { run(compact) } label: {
                Label(model.running ? "Stop" : "Run", systemImage: model.running ? "stop.fill" : "play.fill")
                    .font(.system(size: 14, weight: .semibold)).padding(.horizontal, 18).frame(height: compact ? 41 : 36)
                    .foregroundStyle(.white)
                    .background(model.running ? Color.red : accent, in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(.plain).keyboardShortcut(.return, modifiers: .command).accessibilityIdentifier("run")
        }.padding(.horizontal, compact ? 12 : 20).frame(height: compact ? 58 : 66).background(.background)
    }

    private var tabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(model.tabs, id: \.self) { name in
                    HStack(spacing: 6) {
                        Button(name) { model.choose(name) }.buttonStyle(.plain)
                        icon("xmark", "Close " + name) { model.closeTab(name) }
                    }.padding(.leading, 12).padding(.trailing, 4).font(.system(size: 13))
                        .background(name == model.name && !model.example ? accent.opacity(0.12) : .clear)
                    Divider()
                }
            }
        }.frame(height: 36).disabled(model.running)
    }

    private func console(_ compact: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "terminal").foregroundStyle(.mint)
                Text("Console").font(.system(size: 14, weight: .semibold))
                Spacer()
                if model.running && model.pausedLine == nil { ProgressView().controlSize(.small) }
                Text(model.status).foregroundStyle(model.status == "Error" ? Color.orange : Color.mint)
                if !model.elapsed.isEmpty { Text(model.elapsed).foregroundStyle(.white.opacity(0.6)) }
                icon("arrow.counterclockwise", "Reset console and variables") { model.submit(2) }.disabled(model.running)
                if !compact { icon(consoleOpen ? "chevron.down" : "chevron.up", "Toggle console") { consoleOpen.toggle() } }
            }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 16).frame(height: 44)
            if compact || consoleOpen {
                Divider().overlay(.white.opacity(0.07))
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(model.console.isEmpty ? (model.pausedLine != nil ? "Paused" : (model.running ? "Executing…" : "Ready")) : model.console)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("output").foregroundStyle(.white.opacity(0.9))
                        Color.clear.frame(height: 1).id("bottom")
                    }.padding(.horizontal, 18).padding(.vertical, 9)
                        .onChange(of: model.console) { _, _ in proxy.scrollTo("bottom") }
                }
                HStack(spacing: 10) {
                    Text(">>>").foregroundStyle(.mint)
                    TextField("Python expression", text: $model.line).textFieldStyle(.plain).focused($prompt)
                        .onSubmit { model.submit(1) }.autocorrectionDisabled().accessibilityIdentifier("prompt")
                    icon("arrow.turn.down.left", "Evaluate") { model.submit(1) }.disabled(model.running || model.line.isEmpty)
                }.padding(.horizontal, 18).frame(height: 43).background(.white.opacity(0.06))
            }
        }.font(.system(size: 14, design: .monospaced)).foregroundStyle(.white)
            .background(navy).environment(\.colorScheme, .dark)
    }

    private func pane(_ compact: Bool, _ height: CGFloat) -> some View {
        VStack(spacing: 0) {
            toolbar(compact)
            Divider()
            if compact && !model.bundled { modes(true).padding(.vertical, 9) }
            if let issue = model.errorLine {
                Button("Go to error on line \(issue)") {
                    compactConsole = false
                    model.showingSource = true
                    model.jumpLine = issue
                }.padding(7).foregroundStyle(.red)
            }
            if let line = model.pausedLine {
                HStack {
                    Text("Paused at \(line)").fontWeight(.semibold)
                    ScrollView(.horizontal) {
                        Text(model.variables.replacingOccurrences(of: "\n", with: "     "))
                            .font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                    }
                }.frame(height: 36).padding(.horizontal, 12).background(.yellow.opacity(0.14))
            }
            if !model.bundled && !model.tabs.isEmpty && model.showingSource && !compactConsole { tabStrip }
            if compactConsole && compact && !model.bundled {
                console(true)
            } else if model.showingSource && !model.bundled {
                SourceEditor(model: model, finding: $find).frame(maxHeight: .infinity)
            } else {
                ResultPreview(model: model, compact: compact)
                    .padding(.horizontal, compact ? 12 : 24).padding(.vertical, compact ? 10 : 22)
            }
            if !compact && !model.bundled {
                console(false).frame(height: consoleOpen ? min(228, height * 0.29) : 44)
            }
        }.background(scheme == .dark ? Color(white: 0.10) : Color(red: 0.956, green: 0.963, blue: 0.977))
    }

    var body: some View {
        GeometryReader { bounds in
            let compact = bounds.size.width < 740
            HStack(spacing: 0) {
                if !compact && sidebar && !model.bundled { navigator.frame(width: 222) }
                pane(compact, bounds.size.height).frame(maxWidth: .infinity)
            }.onChange(of: compact) { _, _ in compactConsole = false }
        }
        #if os(iOS)
        .textInputAutocapitalization(.never)
        #endif
        .tint(accent).onAppear { model.open() }
        .sheet(isPresented: $drawer) { navigator.frame(minWidth: 300) }
        .onChange(of: phase) { _, next in if next != .active { _ = model.save() } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.sourceCode, .plainText]) { model.importFile($0) }
        .fileExporter(isPresented: $exporting, document: SourceFile(model.source),
                      contentType: .plainText, defaultFilename: model.name) { result in
            if case let .failure(error) = result { model.problem = error.localizedDescription }
        }
        .alert("PCC Studio", isPresented: Binding(get: { model.problem != nil },
                                                set: { if !$0 { model.problem = nil } })) {
            Button("OK") { model.problem = nil }
        } message: { Text(model.problem ?? "") }
    }
}
