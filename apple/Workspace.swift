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
            try refresh()
            let last = UserDefaults.standard.string(forKey: "lastDocument") ?? ""
            if files.contains(last) { try read(last) }
            else { show(Example.all[0]) }
        } catch { problem = error.localizedDescription }
    }

    private func refresh() throws {
        files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".py") }.sorted()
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

    func add(_ value: String = "") {
        guard save() else { return }
        resetView()
        example = false
        showingSource = true
        var n = 1
        while files.contains("script\(n).py") { n += 1 }
        name = "script\(n).py"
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
            add(value)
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
        let accepted = StudioBridge.shared.submit(request, mode: mode) { [weak self] data, result in
            guard let self else { return }
            self.running = false
            self.pausedLine = nil
            self.elapsed = String(format: "%.0f ms", Date().timeIntervalSince(start) * 1000)
            do {
                guard result != 3 else { throw MountError.malformed }
                try self.mounted.apply(data)
                let text = self.mounted.consoleText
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
            } catch {
                self.status = "Error"
                self.problem = "The Python engine returned an invalid display update."
            }
            if self.check { NSLog("STUDIO_CHECK %@ %d", self.status, self.runs) }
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
        StudioBridge.shared.cancel()
    }

    func resume(_ step: Bool) {
        pausedLine = nil
        status = "Running"
        StudioBridge.shared.resume(singleStep: step)
    }
}
