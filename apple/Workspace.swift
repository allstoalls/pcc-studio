import SwiftUI
import UniformTypeIdentifiers

struct Example: Identifiable {
    let name, symbol, source: String
    var id: String { name }
    static let all = [
        Example(name: "Focus week", symbol: "chart.xyaxis.line", source: """
        # A two-column table becomes an interactive chart.
        days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        sessions = [3, 5, 4, 8, 6, 9, 5]
        minutes = 25

        print("Day,Focus minutes")
        for day, count in zip(days, sessions):
            print(day, count * minutes, sep=",")
        """),
        Example(name: "Reading log", symbol: "book", source: """
        pages = [18, 27, 43, 35, 64, 58]
        total = 0
        print("Week,Pages read")
        for week, value in enumerate(pages):
            total += value
            print("W" + str(week + 1), total, sep=",")
        """),
        Example(name: "Trip budget", symbol: "suitcase", source: """
        costs = {"Train": 140, "Stay": 275, "Food": 94, "Tickets": 75, "Taxi": 33}
        print("Category,Cost in USD")
        for item, cost in costs.items():
            print(item, cost, sep=",")
        """),
        Example(name: "Hello world", symbol: "globe", source: """
        for greeting in ["Hello", "你好", "こんにちは", "Bonjour"]:
            print(greeting + ", Studio!")
        """),
    ]
}

struct SourceFile: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText, .sourceCode] }
    var text: String
    init(_ text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let value = String(data: data, encoding: .utf8)
        else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        text = value
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

@MainActor
final class StudioModel: ObservableObject {
    @Published var source = ""
    @Published var line = ""
    @Published var console = ""
    @Published var status = "Ready"
    @Published var running = false
    @Published var problem: String?
    @Published var files = [String]()
    @Published var projectRoot: URL?
    @Published var loadingFiles = false
    @Published var tree = ProjectTree()
    @Published var showProjectPicker = false
    @Published var showFilePicker = false
    private var externalFiles = [String: URL]()
    private var externalGrants = Set<URL>()
    @Published var navigationMessage = ""
    @Published var destinations = [ProjectLocation]()
    @Published var pendingLocation: ProjectLocation?
    @Published var backStack = [ProjectLocation]()
    @Published var forwardStack = [ProjectLocation]()
    @Published var revealID = UUID()
    private var navigator: ProjectNavigator?
    private var navigationTask: Task<Void, Never>?
    private var folderJobs = [String: Task<Void, Never>]()
    private var grant: URL?
    @Published var layout = DocumentLayout() { didSet { scheduleLayoutSave() } }
    @Published var editor = EditorState()
    @Published var documents = [String: EditorState]()
    @Published var detached = Set<String>()
    @Published var consoleRight = false { didSet { scheduleLayoutSave() } }
    @Published var consoleOpen = true { didSet { scheduleLayoutSave() } }
    @Published var sidebar = true { didSet { scheduleLayoutSave() } }
    let dragScope = UUID().uuidString
    weak var host: AppleApplication?
    private var layoutTask: Task<Void, Never>?
    private var incoming = [URL]()
    private var shuttingDown = false
    @Published var name = "Focus week.py"
    @Published var preview = ""
    #if os(macOS)
    @Published var figure: NSImage?
    #endif
    @Published var elapsed = ""
    @Published var lastSource: String?
    @Published var runs = 0
    @Published var example = true
    @Published var showingSource = false
    @Published var bundled = false
    @Published var breakpoints = Set<Int>()
    @Published var pausedLine: Int?
    @Published var variables = ""
    @Published var jumpLine: Int?
    @Published var errorLine: Int?
    @Published var cursor = 1
    @Published var runLimit = 60
    @Published var index = ProjectIndex()
    @Published var diagnostic: String?
    @Published var diagnosticLine: Int?
    @Published var watches = [String]()
    @Published var libraries = [String]()
    @Published var librariesEnabled = true
    @Published var runtimeModules = [String]()
    @Published var inspecting = false
    private var queuedRun: (Int64, String, String)?
    private var analysis: Task<Void, Never>?
    private var libraryFolder: URL { folder.appendingPathComponent("Libraries", isDirectory: true) }
    private var projectPaths: [String] {
        guard !check else { return [] }
        var paths: [String] = []
        if !example && !bundled {
            paths.append(externalFiles[name]?.deletingLastPathComponent().path ?? folder.path)
        }
        if librariesEnabled {
            if !example && !bundled && !libraries.isEmpty { paths.append(libraryFolder.path) }
            if let site = ProcessInfo.processInfo.environment["PCC_STUDIO_PACKAGE_SITE"], site.hasPrefix("/") {
                paths.append(site)
            }
            if let packages = Bundle.main.url(forResource: "site-packages", withExtension: nil) {
                paths.append(packages.path)
            }
        }
        return paths
    }
    #if os(macOS)
    private let process = ScriptProcess(executable: Bundle.main.executableURL!)
    private let consoleProcess = ConsoleProcess(executable: Bundle.main.executableURL!)
    #endif
    private var savedBreakpoints: [String: Set<Int>] = [:]
    private var mounted = MountedSurface()
    private(set) var folder: URL
    private let defaults: UserDefaults
    private var layoutKey: String { "workspace.v1." + (projectRoot?.path ?? folder.lastPathComponent) }

    init(directory: URL? = nil, defaults: UserDefaults = .standard) {
        let custom = ProcessInfo.processInfo.environment["PCC_STUDIO_WORKSPACE"]
        self.folder = directory ?? custom.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PCC Studio", isDirectory: true)
        self.defaults = defaults
    }
    private let check = CommandLine.arguments.contains("--studio-check")
    private var opened = false
    private var saving: Task<Void, Never>?

    func open() {
        guard !opened else { return }
        opened = true
        if let url = Bundle.main.url(forResource: "main", withExtension: "py") {
            bundled = true
            do {
                source = try String(contentsOf: url, encoding: .utf8)
                submit()
            } catch { problem = error.localizedDescription }
            return
        }
        if check { show(Example.all[0]); return }
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--project"), index + 1 < args.count {
            openProject(URL(fileURLWithPath: (args[index + 1] as NSString).expandingTildeInPath, isDirectory: true))
            return
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            librariesEnabled = defaults.object(forKey: "useLibraries") as? Bool ?? true
            try refresh()
            restoreLayout()
            if let last = layout.selected { try read(last) }
            else if let last = defaults.string(forKey: "lastDocument"), files.contains(last) { try read(last) }
            else if incoming.isEmpty { show(Example.all[0]) }
            drainURLs()
        } catch { problem = error.localizedDescription }
    }

    private func refresh() throws {
        if let root = projectRoot {
            startCatalog(root)
            return
        }
        files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { item in
                guard item.hasSuffix(".py") else { return false }
                let url = folder.appendingPathComponent(item)
                let properties = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                return properties?.isRegularFile == true && properties?.isSymbolicLink != true
            }.sorted()
        if FileManager.default.fileExists(atPath: libraryFolder.path) {
            libraries = try FileManager.default.contentsOfDirectory(atPath: libraryFolder.path)
                .filter { $0.hasSuffix(".py") }.sorted()
        }
    }

    private func makeEditor(_ value: String, baseline: String? = nil) -> EditorState {
        let buffer = EditorState()
        buffer.text = value
        buffer.baseline = baseline
        buffer.onDefinition = { [weak self, weak buffer] offset in
            guard let self, let buffer else { return }
            if self.editor !== buffer, let file = self.documents.first(where: { $0.value === buffer })?.key {
                self.choose(file)
            }
            if self.editor === buffer { self.definition(at: offset) }
        }
        buffer.onChange = { [weak self, weak buffer] value in
            guard let self, let buffer else { return }
            if self.editor === buffer { self.edit(value) }
            else if self.documents.values.contains(where: { $0 === buffer }) {
                buffer.text = value
                self.scheduleSave()
            }
        }
        return buffer
    }

    private func load(_ filename: String) throws -> EditorState {
        if let buffer = documents[filename] { return buffer }
        guard let url = ProjectPaths.resolve(filename, in: folder.resolvingSymlinksInPath()),
              projectRoot != nil || files.contains(filename) else { throw CocoaError(.fileNoSuchFile) }
        let value = try String(contentsOf: url, encoding: .utf8)
        let buffer = makeEditor(value, baseline: value)
        documents[filename] = buffer
        return buffer
    }

    private func read(_ filename: String) throws {
        let next = try load(filename)
        if !example && editor === next { showingSource = true; return }
        resetView()
        example = false
        name = filename
        breakpoints = savedBreakpoints[name] ?? []
        layout.open(filename)
        editor = next
        source = next.text
        showingSource = true
        if projectRoot == nil { defaults.set(name, forKey: "lastDocument") }
    }

    private func resetView() {
        navigationTask?.cancel()
        navigationMessage = ""
        pendingLocation = nil
        diagnostic = nil
        diagnosticLine = nil
        analysis?.cancel()
        savedBreakpoints[name] = breakpoints
        breakpoints = []
        errorLine = nil
        jumpLine = nil
        preview = ""
        #if os(macOS)
        figure = nil
        #endif
        lastSource = nil
        console = ""
        elapsed = ""
        status = "Ready"
        line = ""
    }

    func show(_ item: Example) {
        guard !running, save() else { return }
        resetView()
        example = true
        showingSource = false
        name = item.name + ".py"
        editor = makeEditor(item.source)
        source = item.source
        // Only the bundled examples run automatically.
        submit()
    }

    func choose(_ filename: String) {
        guard !running, files.contains(filename) || projectRoot != nil || externalFiles[filename] != nil,
              save() else { return }
        if detached.contains(filename) {
            _ = host?.routeWindow?("openWindow", filename)
            return
        }
        do { try read(filename) } catch { problem = error.localizedDescription }
    }

    func closeTab(_ filename: String) {
        guard !running, layout.all.contains(filename), save() else { return }
        var next = layout
        next.close(filename)
        do {
            for id in [next.first.selected, next.second.selected].compactMap({ $0 }) { _ = try load(id) }
            layout = next
            documents.removeValue(forKey: filename)
            if let url = externalFiles.removeValue(forKey: filename), externalGrants.remove(url) != nil {
                url.stopAccessingSecurityScopedResource()
            }
            if !example && filename == name {
                if let current = layout.selected { try read(current) }
                else {
                    if projectRoot == nil { defaults.removeObject(forKey: "lastDocument"); show(Example.all[0]) }
                    else { clearDocument() }
                }
            }
        } catch { problem = error.localizedDescription }
    }

    func add(_ value: String = "", preferredName: String = "") {
        guard !running, !bundled, save() else { return }
        resetView()
        example = false
        showingSource = true
        var n = 1
        while files.contains("script\(n).py") || FileManager.default.fileExists(atPath: folder.appendingPathComponent("script\(n).py").path) { n += 1 }
        name = "script\(n).py"
        if preferredName.hasSuffix(".py"), !files.contains(preferredName),
           !FileManager.default.fileExists(atPath: folder.appendingPathComponent(preferredName).path),
           preferredName == (preferredName as NSString).lastPathComponent {
            name = preferredName
        }
        editor = makeEditor(value)
        documents[name] = editor
        layout.open(name)
        source = value
        _ = save()
    }

    func importFile(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: 1048577) ?? Data()
            guard data.count <= 1024 * 1024, let value = String(data: data, encoding: .utf8)
            else { problem = "Choose a UTF-8 Python file up to 1 MiB."; return }
            add(value, preferredName: url.lastPathComponent)
        } catch { problem = error.localizedDescription }
    }

    func edit(_ value: String) {
        guard !bundled, opened else { return }
        if example {
            var index = 1
            var filename = name
            while files.contains(filename) {
                filename = String(name.dropLast(3)) + " \(index).py"
                index += 1
            }
            name = filename
            example = false
            documents[name] = editor
            layout.open(name)
        }
        editor.text = value
        source = value
        scheduleSave()
    }

    private func scheduleSave() {
        if check { return }
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            if !Task.isCancelled { _ = save() }
        }
    }

    func save() -> Bool {
        saving?.cancel()
        guard !bundled, !check, opened else { return true }
        do {
            for (id, buffer) in documents where buffer.baseline != buffer.text {
                let url = externalFiles[id] ?? folder.appendingPathComponent(id)
                if let baseline = buffer.baseline {
                    guard try String(contentsOf: url, encoding: .utf8) == baseline else {
                        throw ProjectError.conflict
                    }
                    try buffer.text.write(to: url, atomically: true, encoding: .utf8)
                } else {
                    try Data(buffer.text.utf8).write(to: url, options: .withoutOverwriting)
                }
                buffer.baseline = buffer.text
                if externalFiles[id] == nil && !files.contains(id) { try refresh() }
            }
            if !example && projectRoot == nil { defaults.set(name, forKey: "lastDocument") }
            saveLayout()
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    func submit(_ mode: Int64 = 0) {
        if inspecting {
            queuedRun = (mode, name, mode == 1 ? line : source)
            return
        }
        let script = mode == 0 || mode == 3
        guard !running, !script || save() else { return }
        let request = script ? source : (mode == 1 ? line : "")
        if mode == 1 && request.isEmpty { return }
        if mode == 3 {
            showingSource = true
            StudioBridge.shared.configure(breakpoints) { [weak self] line, locals in
                guard let self, self.running else { return }
                self.pausedLine = line
                self.jumpLine = line
                self.variables = locals
                self.status = "Paused"
            }
        }
        errorLine = nil
        let start = Date()
        let complete: (String, Int64) -> Void = { [weak self] text, result in
            guard let self else { return }
            self.running = false
            defer { self.drainURLs() }
            self.pausedLine = nil
            self.elapsed = String(format: "%.0f ms", Date().timeIntervalSince(start) * 1000)
            if result != 3 {
                if script {
                    self.preview = text
                    #if os(macOS)
                    self.figure = mode == 0 && result == 0 ? self.process.figure.flatMap(NSImage.init(data:)) : nil
                    #endif
                    self.lastSource = request
                    self.runs += 1
                    if result == 1, let tag = text.range(of: "File \"main.py\", line ", options: .backwards) {
                        self.errorLine = Int(text[tag.upperBound...].prefix(while: { $0.isNumber }))
                    }
                }
                if mode == 1 {
                    let separator = self.console.isEmpty || self.console.hasSuffix("\n") ? "" : "\n"
                    self.console = String((self.console + separator + ">>> " + request + "\n" + text).suffix(64000))
                } else { self.console = text }
                self.status = result == 1 ? "Error" : (result == 2 ? "Stopped" : (mode == 2 ? "Ready" : "Finished"))
            } else {
                self.status = "Error"
                self.problem = "The Python engine returned an invalid display update."
            }
            if self.check { NSLog("STUDIO_CHECK %@ %d", self.status, self.runs) }
        }
        var accepted = false
        #if os(macOS)
        if mode == 2 { consoleProcess.close() }
        if mode == 1 {
            do {
                try consoleProcess.run(request, seconds: runLimit, paths: projectPaths, completion: complete)
                accepted = true
            } catch { problem = error.localizedDescription; return }
        } else if mode == 0 {
            guard request.utf8.count <= 1048576 else { problem = "Scripts are limited to 1 MiB."; return }
            do {
                try process.run(request, seconds: runLimit, paths: projectPaths, completion: complete)
                accepted = true
            } catch { problem = error.localizedDescription; return }
        }
        #endif
        if !accepted {
            var message = request
            var wireMode = mode
            if mode != 2 && !projectPaths.isEmpty {
                guard let bytes = try? JSONEncoder().encode(ProjectRun(source: request, paths: projectPaths)),
                      let text = String(data: bytes, encoding: .utf8) else {
                    problem = "Cannot prepare the project request."
                    return
                }
                message = text
                wireMode += 16
            }
            accepted = StudioBridge.shared.submit(message, mode: wireMode, seconds: runLimit) { [weak self] data, result in
                guard let self else { return }
                do {
                    guard result != 3 else { throw MountError.malformed }
                    try self.mounted.apply(data)
                    complete(self.mounted.consoleText, result)
                } catch { complete("", 3) }
            }
        }
        if accepted {
            running = true
            status = "Running"
            elapsed = ""
            if mode == 1 { line = "" }
            if script { console = "" }
        } else { problem = "The engine is busy or this script exceeds 1 MiB." }
    }

    func stop() {
        status = "Stopping"
        #if os(macOS)
        process.stop()
        consoleProcess.stop()
        #endif
        StudioBridge.shared.cancel()
    }

    func shutdown() {
        shuttingDown = true
        navigationTask?.cancel()
        for job in folderJobs.values { job.cancel() }
        folderJobs.removeAll()
        grant?.stopAccessingSecurityScopedResource()
        grant = nil
        releaseFiles()
        analysis?.cancel()
        layoutTask?.cancel()
        saving?.cancel()
        #if os(macOS)
        process.close()
        consoleProcess.close()
        #endif
        StudioBridge.shared.close()
    }

    func resume(_ step: Bool) {
        pausedLine = nil
        status = "Running"
        StudioBridge.shared.resume(singleStep: step)
    }

    func searchProject() async {
        let directory = folder, names = files, file = name, text = source
        let job = Task.detached(priority: .userInitiated) {
            ProjectIndex(folder: directory, names: names, current: file, source: text)
        }
        let result = await withTaskCancellationHandler(operation: { await job.value },
                                                       onCancel: { job.cancel() })
        if !Task.isCancelled && name == file && text == source { index = result }
    }

    func applyRename(_ updates: [String: String]) throws {
        guard !example, !running, !check, !bundled, index.files[name] == source else {
            throw ProjectError.conflict
        }
        saving?.cancel()
        try index.apply(updates, in: folder)
        for (id, changed) in updates {
            documents[id]?.baseline = changed
            documents[id]?.text = changed
        }
        if let changed = updates[name] { source = changed }
        index = ProjectIndex()
        scheduleCheck()
    }

    func scheduleCheck() {
        analysis?.cancel()
        diagnostic = nil
        diagnosticLine = nil
        guard !bundled, !running, projectRoot == nil else { return }
        analysis = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(420)) } catch { return }
            guard let self, !self.running, !Task.isCancelled else { return }
            await self.searchProject()
            if !Task.isCancelled { self.inspect(4) }
        }
    }

    func inspect(_ mode: Int64) {
        guard !running, !inspecting, mode == 4 || mode == 5 else { return }
        let text = source, file = name
        inspecting = StudioBridge.shared.submit(mode == 4 ? text : "", mode: mode) { [weak self] data, result in
            guard let self else { return }
            self.inspecting = false
            defer {
                if let (next, previous, request) = self.queuedRun {
                    self.queuedRun = nil
                    if previous == self.name && request == (next == 1 ? self.line : self.source) {
                        self.submit(next)
                    }
                }
            }
            do {
                try self.mounted.apply(data)
                let value = self.mounted.consoleText
                if mode == 5 {
                    self.runtimeModules = value.components(separatedBy: "\n")
                } else if self.source == text && self.name == file {
                    let lines = value.components(separatedBy: "\n")
                    self.diagnosticLine = result == 1 ? Int(lines.first ?? "") : nil
                    self.diagnostic = result == 1 ? lines.dropFirst().joined(separator: " ") : nil
                }
            } catch { self.problem = "Unable to inspect this script." }
        }
    }

    func enableLibraries(_ enabled: Bool) {
        librariesEnabled = enabled
        if !check { defaults.set(enabled, forKey: "useLibraries") }
        submit(2)
    }

    func installModule(_ url: URL) throws {
        let module = url.deletingPathExtension().lastPathComponent
        guard url.pathExtension == "py", ProjectIndex.valid(module),
              !PythonText.words.contains(module), !libraries.contains(url.lastPathComponent),
              !files.contains(url.lastPathComponent), !runtimeModules.contains(module),
              !running, !check, !bundled else { throw ProjectError.invalidName }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let bytes = try input.read(upToCount: 1048577) ?? Data()
        guard bytes.count <= 1048576, String(data: bytes, encoding: .utf8) != nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try FileManager.default.createDirectory(at: libraryFolder, withIntermediateDirectories: true)
        try bytes.write(to: libraryFolder.appendingPathComponent(url.lastPathComponent), options: .withoutOverwriting)
        try refresh()
        enableLibraries(true)
    }
}

private struct SavedWorkspace: Codable {
    var layout: DocumentLayout
    var sidebar, consoleOpen, consoleRight: Bool
    var detached: [String]
}

extension StudioModel {
    private func scheduleLayoutSave() {
        layoutTask?.cancel()
        guard opened, !bundled, !check, !shuttingDown else { return }
        layoutTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            self?.saveLayout()
        }
    }

    private func saveLayout() {
        guard opened, !bundled, !check, !shuttingDown else { return }
        let saved = SavedWorkspace(layout: layout, sidebar: sidebar, consoleOpen: consoleOpen,
                                   consoleRight: consoleRight, detached: detached.sorted())
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: layoutKey) }
    }

    private func restoreLayout() {
        guard let data = defaults.data(forKey: layoutKey), data.count < 1024 * 1024,
              var saved = try? JSONDecoder().decode(SavedWorkspace.self, from: data) else { return }
        saved.layout.restore(available: files)
        for id in [saved.layout.first.selected, saved.layout.second.selected].compactMap({ $0 }) {
            if (try? load(id)) == nil { saved.layout.close(id) }
        }
        layout = saved.layout
        sidebar = saved.sidebar
        consoleOpen = saved.consoleOpen
        consoleRight = saved.consoleRight
        for file in saved.detached where files.contains(file) && !layout.all.contains(file) {
            if (try? load(file)) != nil && host?.routeWindow?("openWindow", file) == true {
                detached.insert(file)
            } else { layout.first.ids.append(file) }
        }
        if layout.selected == nil { layout.first.selected = layout.first.ids.first }
    }

    func cycle(_ step: Int) {
        let ids = layout.all
        guard !ids.isEmpty else { return }
        let index = ids.firstIndex(of: name) ?? 0
        choose(ids[(index + step + ids.count) % ids.count])
    }

    @discardableResult func move(_ id: String, second: Bool, onto target: String? = nil) -> Bool {
        guard !running, !example, save() else { return false }
        var next = layout
        guard next.move(id, toSecond: second, onto: target) else { return false }
        // Moving a file to the side leaves execution attached to the first pane.
        if second && target == nil { next.secondaryActive = false }
        do {
            for name in [next.first.selected, next.second.selected].compactMap({ $0 }) { _ = try load(name) }
            layout = next
            if let active = next.selected { try read(active) }
            return true
        } catch { problem = error.localizedDescription; return false }
    }

    func join() {
        guard !running else { return }
        layout.merge()
    }

    @discardableResult func detach(_ file: String) -> Bool {
        guard !running, !example, layout.all.contains(file), save() else { return false }
        var next = layout
        next.close(file)
        do {
            _ = try load(file)
            if let active = next.selected { _ = try load(active) }
            guard host?.routeWindow?("openWindow", file) == true else { return false }
            detached.insert(file)
            layout = next
            if let active = next.selected { try read(active) }
            else { show(Example.all[0]); showingSource = true }
            return true
        } catch { problem = error.localizedDescription; return false }
    }

    func dock(_ file: String) {
        if host?.closingWorkspace == true { return }
        guard detached.remove(file) != nil else { return }
        if !layout.all.contains(file) { layout.first.ids.append(file) }
        if layout.first.selected == nil { layout.first.selected = file }
        if !running && !shuttingDown { choose(file) }
    }

    // A deep link selects an existing workspace file. A file URL imports a
    // bounded UTF-8 copy. Neither entry point accepts source to execute.
    func receive(_ url: URL) -> Bool {
        guard !check, !bundled, !shuttingDown, incoming.count < 32,
              url.absoluteString.utf8.count <= 65536 else { return false }
        if url.isFileURL {
            if url.hasDirectoryPath {
                if opened { openProject(url) } else { incoming.append(url) }
                return true
            }
            guard (url.host ?? "").isEmpty || url.host == "localhost",
                  url.pathExtension.lowercased() == "py", !url.path.hasPrefix("//") else { return false }
        } else if Self.linkName(url) == nil { return false }
        incoming.append(url)
        drainURLs()
        return true
    }

    static func linkName(_ url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "pccstudio", parts.host == "open", parts.user == nil, parts.password == nil,
              parts.path.isEmpty, parts.fragment == nil, parts.port == nil, parts.queryItems?.count == 1,
              let query = parts.queryItems?.first, query.name == "name", let name = query.value,
              name.hasSuffix(".py"), !name.contains("/"), !name.contains("\0") else { return nil }
        return name
    }

    private func drainURLs() {
        guard opened, !running, !shuttingDown, !bundled else { return }
        let batch = incoming
        incoming.removeAll()
        for url in batch {
            if url.isFileURL {
                if url.hasDirectoryPath { openProject(url); continue }
                if url.standardizedFileURL.deletingLastPathComponent() == folder.standardizedFileURL,
                   files.contains(url.lastPathComponent) { choose(url.lastPathComponent) }
                else { openFile(url) }
            } else if let file = Self.linkName(url), files.contains(file) { choose(file) }
            else { problem = "The requested script is not in this workspace." }
        }
    }
}

extension StudioModel {
    private func releaseFiles() {
        for url in externalGrants { url.stopAccessingSecurityScopedResource() }
        externalGrants.removeAll()
        externalFiles.removeAll()
    }

    func openFile(_ url: URL) {
        guard !running, !bundled, !check, url.isFileURL, save() else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        var retained = false
        defer { if scoped && !retained { url.stopAccessingSecurityScopedResource() } }
        do {
            let path = url.standardizedFileURL.path
            let prefix = folder.standardizedFileURL.path + "/"
            let key = path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
            if documents[key] != nil { choose(key); return }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  (values.fileSize ?? Int.max) <= 4 * 1024 * 1024 else {
                throw CocoaError(.fileReadTooLarge)
            }
            let text = try String(contentsOf: url, encoding: .utf8)
            if !path.hasPrefix(prefix) || !ProjectPaths.allowed(key) {
                externalFiles[key] = url
                if scoped { externalGrants.insert(url); retained = true }
            } else if !files.contains(key) { files.append(key) }
            documents[key] = makeEditor(text, baseline: text)
            try read(key)
        } catch { problem = error.localizedDescription }
    }

    private func clearDocument() {
        resetView()
        example = false
        name = ""
        source = ""
        editor = makeEditor("")
        showingSource = true
    }

    func openProject(_ url: URL) {
        guard !running, !bundled, !check, !inspecting else {
            problem = "Stop the active operation before switching projects."
            return
        }
        guard detached.isEmpty else { problem = "Dock detached windows before switching projects."; return }
        if !documents.isEmpty && !save() { return }
        let scoped = url.startAccessingSecurityScopedResource()
        let root = url.standardizedFileURL.resolvingSymlinksInPath()
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &directory), directory.boolValue,
              FileManager.default.isReadableFile(atPath: root.path), root.path != "/" else {
            if scoped { url.stopAccessingSecurityScopedResource() }
            problem = "Choose a readable project directory."
            return
        }
        for job in folderJobs.values { job.cancel() }
        folderJobs.removeAll()
        layoutTask?.cancel()
        releaseFiles()
        grant?.stopAccessingSecurityScopedResource()
        grant = scoped ? url : nil
        folder = root
        projectRoot = root
        clearDocument()
        files = []
        tree = ProjectTree()
        libraries = []
        index = ProjectIndex()
        documents = [:]
        savedBreakpoints = [:]
        backStack = []
        forwardStack = []
        destinations = []
        layout = DocumentLayout()
        navigator = ProjectNavigator(root: root)
        if let data = defaults.data(forKey: layoutKey),
           let saved = try? JSONDecoder().decode(SavedWorkspace.self, from: data) {
            files = (saved.layout.all + saved.detached).filter { ProjectPaths.resolve($0, in: root) != nil }
            restoreLayout()
        }
        let choices = [layout.selected, root.lastPathComponent + "/__main__.py", "__main__.py", "main.py"]
        for candidate in choices.compactMap({ $0 }) where ProjectPaths.resolve(candidate, in: root) != nil {
            if !files.contains(candidate) { files.append(candidate) }
            do { try read(candidate); break } catch { problem = error.localizedDescription }
        }
        startCatalog(root)
    }

    private func startCatalog(_ root: URL) {
        expand("", refresh: true)
    }

    func expand(_ path: String, refresh: Bool = false) {
        guard let root = projectRoot, refresh || !tree.loaded(path), folderJobs[path] == nil else { return }
        if path.isEmpty { loadingFiles = true }
        folderJobs[path] = Task { [weak self] in
            let job = Task.detached(priority: .userInitiated) { try ProjectTree.entries(in: root, folder: path) }
            let result = await withTaskCancellationHandler(operation: { await job.result }, onCancel: { job.cancel() })
            guard let self, !Task.isCancelled, self.projectRoot == root else { return }
            self.folderJobs[path] = nil
            if path.isEmpty { self.loadingFiles = false }
            switch result {
            case .success(let rows):
                self.tree.publish(rows, in: path)
                self.files = Array(Set(self.files + rows.filter { !$0.folder }.map(\.id))).sorted()
            case .failure(let error):
                self.problem = error.localizedDescription
            }
        }
    }

    private var location: ProjectLocation {
        ProjectLocation(file: name, line: cursor, range: editor.selection)
    }

    func definition(at offset: Int? = nil) {
        guard !running, !example, !bundled, !name.isEmpty else { return }
        navigationTask?.cancel()
        let id = name, version = source, pos = offset ?? editor.selection.location
        let engine = navigator ?? ProjectNavigator(root: folder.resolvingSymlinksInPath())
        navigator = engine
        let overlays = documents.mapValues { $0.text }
        navigationMessage = "Finding definition…"
        navigationTask = Task { [weak self] in
            let hits = await engine.definitions(file: id, offset: pos, overlays: overlays)
            guard let self, !Task.isCancelled, self.name == id, self.source == version else { return }
            self.navigationMessage = hits.isEmpty ? "No local definition" : ""
            if hits.count == 1 { self.jump(hits[0]) } else { self.destinations = hits }
        }
    }

    func jump(_ target: ProjectLocation, direction: Int = 0) {
        guard !running, save() else { return }
        let origin = location
        do {
            let buffer = try load(target.file)
            guard NSMaxRange(target.range) <= buffer.text.utf16.count else { throw ProjectError.conflict }
            if detached.contains(target.file) {
                guard host?.routeWindow?("closeScene", target.file) == true else { return }
            }
            try read(target.file)
            editor.showIR = false
            if direction < 0 { _ = backStack.popLast(); forwardStack.append(origin) }
            else {
                if direction > 0 { _ = forwardStack.popLast() } else { forwardStack = [] }
                backStack.append(origin)
                if backStack.count > 128 { backStack.removeFirst() }
            }
            pendingLocation = target
            revealID = UUID()
            destinations = []
        } catch { problem = error.localizedDescription }
    }
}

private struct ProjectRun: Encodable {
    let source: String
    let paths: [String]
}
