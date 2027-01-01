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
    @Published var tabs = [String]()
    @Published var name = "Focus week.py"
    @Published var preview = ""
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
        guard !example, !bundled, !check else { return [] }
        return [folder.path] + (librariesEnabled && !libraries.isEmpty ? [libraryFolder.path] : [])
    }
    #if os(macOS)
    private let process = ScriptProcess(executable: Bundle.main.executableURL!)
    #endif
    private var savedBreakpoints: [String: Set<Int>] = [:]
    private var mounted = MountedSurface()
    private let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PCC Studio", isDirectory: true)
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
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            librariesEnabled = UserDefaults.standard.object(forKey: "useLibraries") as? Bool ?? true
            try refresh()
            let last = UserDefaults.standard.string(forKey: "lastDocument") ?? ""
            if files.contains(last) { try read(last) }
            else { show(Example.all[0]) }
        } catch { problem = error.localizedDescription }
    }

    private func refresh() throws {
        files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".py") }.sorted()
        if FileManager.default.fileExists(atPath: libraryFolder.path) {
            libraries = try FileManager.default.contentsOfDirectory(atPath: libraryFolder.path)
                .filter { $0.hasSuffix(".py") }.sorted()
        }
    }

    private func read(_ filename: String) throws {
        let value = try String(contentsOf: folder.appendingPathComponent(filename), encoding: .utf8)
        resetView()
        example = false
        name = filename
        breakpoints = savedBreakpoints[name] ?? []
        if !tabs.contains(name) { tabs.append(name) }
        source = value
        showingSource = true
        UserDefaults.standard.set(name, forKey: "lastDocument")
    }

    private func resetView() {
        diagnostic = nil
        diagnosticLine = nil
        analysis?.cancel()
        savedBreakpoints[name] = breakpoints
        breakpoints = []
        errorLine = nil
        jumpLine = nil
        preview = ""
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
        source = item.source
        // Only the bundled examples run automatically.
        submit()
    }

    func choose(_ filename: String) {
        guard !running, files.contains(filename), save() else { return }
        do { try read(filename) } catch { problem = error.localizedDescription }
    }

    func closeTab(_ filename: String) {
        guard !running, save() else { return }
        tabs.removeAll { $0 == filename }
        if !example && filename == name {
            if let last = tabs.last { choose(last) } else { show(Example.all[0]) }
        }
    }

    func add(_ value: String = "", preferredName: String = "") {
        guard save() else { return }
        resetView()
        example = false
        showingSource = true
        var n = 1
        while files.contains("script\(n).py") { n += 1 }
        name = "script\(n).py"
        if preferredName.hasSuffix(".py"), !files.contains(preferredName),
           preferredName == (preferredName as NSString).lastPathComponent {
            name = preferredName
        }
        source = value
        _ = save()
    }

    func importFile(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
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
        }
        source = value
        if check { return }
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            if !Task.isCancelled { _ = save() }
        }
    }

    func save() -> Bool {
        saving?.cancel()
        guard !bundled, !check, !example, opened else { return true }
        do {
            try source.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
            if !files.contains(name) { try refresh() }
            if !tabs.contains(name) { tabs.append(name) }
            UserDefaults.standard.set(name, forKey: "lastDocument")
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
            self.pausedLine = nil
            self.elapsed = String(format: "%.0f ms", Date().timeIntervalSince(start) * 1000)
            if result != 3 {
                if script {
                    self.preview = text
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
        if mode == 0 {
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
        #endif
        StudioBridge.shared.cancel()
    }

    func shutdown() {
        analysis?.cancel()
        #if os(macOS)
        process.close()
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
        if let changed = updates[name] { source = changed }
        index = ProjectIndex()
        scheduleCheck()
    }

    func scheduleCheck() {
        analysis?.cancel()
        diagnostic = nil
        diagnosticLine = nil
        guard !bundled, !running else { return }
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
        if !check { UserDefaults.standard.set(enabled, forKey: "useLibraries") }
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

private struct ProjectRun: Encodable {
    let source: String
    let paths: [String]
}
