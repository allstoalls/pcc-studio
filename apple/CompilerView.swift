#if os(macOS)
import SwiftUI

// Compile a frozen editor buffer in a private directory. The result stays
// separate from the interactive session. No linked program is started.
final class IRRequest: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var cancelled = false

    static func compiler() -> URL? {
        let env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser
        var paths = [home.appendingPathComponent(".local/bin/pcc1").path]
        if let custom = env["PCC1"], custom.hasPrefix("/") { paths.insert(custom, at: 0) }
        paths += (env["PATH"] ?? "").split(separator: ":").filter { $0.hasPrefix("/") }.map { $0 + "/pcc1" }
        guard let path = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        return URL(fileURLWithPath: path).resolvingSymlinksInPath()
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
        if process.isRunning { process.terminate() }
    }

    func compile(_ compiler: URL, file: String, source: String) throws -> String {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let input = dir.appendingPathComponent((file as NSString).lastPathComponent)
        let output = dir.appendingPathComponent("module.ll")
        let errors = dir.appendingPathComponent("messages.log")
        try Data(source.utf8).write(to: input)
        fm.createFile(atPath: errors.path, contents: nil)
        let log = try FileHandle(forWritingTo: errors)
        defer { try? log.close() }
        process.executableURL = compiler
        process.currentDirectoryURL = dir
        // Inspect a library module with unresolved cross-module references.
        // Executable mode would pull a whole project into this single-file view.
        process.arguments = ["--python-library", "--emit-llvm=" + output.path, input.path]
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "PCC_PACKAGE_SITE")
        env.removeValue(forKey: "PYTHONPATH")
        env["PCC_PY_FRONTEND_JOBS"] = "1"
        process.environment = env
        process.standardOutput = log
        process.standardError = log
        process.standardInput = FileHandle.nullDevice
        try lock.withLock {
            if cancelled { throw CancellationError() }
            try process.run()
        }
        let deadline = DispatchWorkItem { [weak self] in self?.stop() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: deadline)
        process.waitUntilExit()
        deadline.cancel()
        if lock.withLock({ cancelled }) { return "Compilation stopped or exceeded 60 seconds." }
        let success = process.terminationStatus == 0 && fm.fileExists(atPath: output.path)
        let inputFile = try FileHandle(forReadingFrom: success ? output : errors)
        defer { try? inputFile.close() }
        let bytes = try inputFile.read(upToCount: 4194305) ?? Data()
        let body = String(decoding: bytes.prefix(4194304), as: UTF8.self)
        if !success { return "Compiler exited with status \(process.terminationStatus).\n" + body }
        return body + (bytes.count > 4194304 ? "\n; Preview limited to the first 4 MiB." : "")
    }
}

struct CompilerView: View {
    let source: String
    let file: String
    @State private var request = IRRequest()
    @State private var result: String?
    @State private var functionsOnly = false
    private let compiler = IRRequest.compiler()

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(compiler?.path ?? "Install pcc1 or set PCC1 to an executable path.")
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                Toggle("Functions only", isOn: $functionsOnly).disabled(result == nil)
            }.padding(.horizontal, 12)
            if let result {
                let text = functionsOnly ? result.split(separator: "\n").filter { $0.hasPrefix("define ") }
                    .joined(separator: "\n") : result
                IRText(text: text)
            } else {
                if compiler != nil { ProgressView("Compiling current buffer…") }
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            guard let compiler else { return }
            let job = request
            do {
                result = try await Task.detached(priority: .userInitiated) {
                    try job.compile(compiler, file: file, source: source)
                }.value
            } catch { result = error.localizedDescription }
        }.onDisappear { request.stop() }
    }
}

private struct IRText: NSViewRepresentable {
    let text: String
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let view = scroll.documentView as! NSTextView
        view.isEditable = false
        view.isRichText = false
        view.isSelectable = true
        view.usesFindBar = true
        view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        view.isHorizontallyResizable = true
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = NSSize(width: 1e7, height: 1e7)
        view.textContainerInset = NSSize(width: 8, height: 10)
        view.setAccessibilityLabel("Module LLVM IR")
        scroll.hasHorizontalScroller = true
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        view.string = text
        view.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }
}
#endif
