#if os(macOS)
import Foundation
import Darwin
import ImageIO

// Ordinary Run gets a private process. The console has its own worker.
// Debugging still uses the persistent bridge. Neither mode grants isolation from the user's files.
@MainActor
final class ScriptProcess {
    private var active: Process?
    private var cancelled = false
    private(set) var figure: Data?

    // Capture an explicit image result before the worker directory is released.
    // Refuse links, oversized files and excessive decoded pixel counts.
    static func readFigure(in directory: URL) -> Data? {
        let file = directory.appendingPathComponent("figure.png")
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink != true,
              let stream = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? stream.close() }
        guard let data = try? stream.read(upToCount: 16 * 1024 * 1024 + 1),
              data.count <= 16 * 1024 * 1024,
              let image = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(image) as String? == "public.png",
              let fields = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [String: Any],
              let w = fields[kCGImagePropertyPixelWidth as String] as? Int,
              let h = fields[kCGImagePropertyPixelHeight as String] as? Int,
              (1...8192).contains(w), (1...8192).contains(h), w * h <= 24000000 else { return nil }
        return data
    }
    private var timeout: Task<Void, Never>?
    private var directory: URL?
    private let executable: URL

    init(executable: URL) { self.executable = executable }

    func run(_ source: String, seconds: Int, paths: [String] = [],
             completion: @escaping (String, Int64) -> Void) throws {
        guard active == nil, source.utf8.count <= 1048576 else {
            throw CocoaError(.fileWriteFileExists)
        }
        figure = nil
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("studio-" + UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        do {
            let program = folder.appendingPathComponent("main.py")
            let result = folder.appendingPathComponent("output")
            try source.write(to: program, atomically: true, encoding: .utf8)
            try Data().write(to: result)
            let output = try FileHandle(forWritingTo: result)
            defer { try? output.close() }
            let child = Process()
            child.executableURL = executable
            child.arguments = ["--studio-file", program.path] + paths
            child.currentDirectoryURL = folder
            var environment = ProcessInfo.processInfo.environment
            environment["MPLBACKEND"] = "Agg"
            environment["MPLCONFIGDIR"] = folder.appendingPathComponent("plot-config").path
            child.environment = environment
            child.standardInput = FileHandle.nullDevice
            child.standardOutput = output
            child.standardError = output
            child.terminationHandler = { [weak self] process in
                Task { @MainActor in
                    defer { try? FileManager.default.removeItem(at: folder) }
                    guard let self, self.active === process else { return }
                    self.timeout?.cancel()
                    self.timeout = nil
                    self.active = nil
                    self.directory = nil
                    if self.cancelled {
                        completion("", 2)
                        return
                    }
                    var text = ""
                    if let file = try? FileHandle(forReadingFrom: result) {
                        defer { try? file.close() }
                        let data = (try? file.read(upToCount: StudioBridge.capacity)) ?? Data()
                        text = String(decoding: data, as: UTF8.self)
                    }
                    let valid = process.terminationReason == .exit && process.terminationStatus == 0
                    if valid { self.figure = Self.readFigure(in: folder) }
                    if process.terminationReason == .uncaughtSignal {
                        text += "\nPCC worker terminated by signal \(process.terminationStatus)."
                    } else if !valid && text.isEmpty {
                        text = "PCC worker exited with status \(process.terminationStatus)."
                    }
                    completion(text, valid ? 0 : 1)
                }
            }
            cancelled = false
            try child.run()
            active = child
            directory = folder
            timeout = Task { [weak self, weak child] in
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                if let self, let child, self.active === child { self.stop() }
            }
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }

    func stop() {
        guard let process = active, process.isRunning else { return }
        cancelled = true
        // A script can block inside a native call or intercept a normal termination.
        // Only this worker belongs to this request.
        _ = Darwin.kill(process.processIdentifier, SIGKILL)
    }

    func close() {
        timeout?.cancel()
        stop()
        if let directory { try? FileManager.default.removeItem(at: directory) }
        active = nil
    }
}

// A native extension can abort or fault without raising a Python exception.
// Keep one process for the lifetime of the Mac console's namespace. Only
// explicit submissions go over the pipe, never a replay after a failed run.
@MainActor
final class ConsoleProcess {
    private struct Reply: Decodable, Sendable {
        let text: String
        let status: Int64
    }

    private let executable: URL
    private var process: Process?
    private var paths: [String] = []
    private var input: FileHandle?
    private var output: FileHandle?
    private var timeout: Task<Void, Never>?
    private var stopped = false

    init(executable: URL) { self.executable = executable }

    private func start(paths: [String]) throws {
        let child = Process()
        let requests = Pipe(), replies = Pipe()
        child.executableURL = executable
        child.arguments = ["--studio-console"] + paths
        child.standardInput = requests
        child.standardOutput = replies
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("console-" + UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        child.currentDirectoryURL = folder
        child.terminationHandler = { _ in try? FileManager.default.removeItem(at: folder) }
        var environment = ProcessInfo.processInfo.environment
        environment["MPLBACKEND"] = "Agg"
        environment["MPLCONFIGDIR"] = folder.appendingPathComponent("plot-config").path
        child.environment = environment
        let writer = requests.fileHandleForWriting
        _ = Darwin.fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try child.run() }
        catch {
            try? manager.removeItem(at: folder)
            throw error
        }
        self.paths = paths
        process = child
        input = writer
        output = replies.fileHandleForReading
    }

    private nonisolated static func exchange(_ request: Data, input: FileHandle,
                                              output: FileHandle, child: Process) -> Reply {
        do {
            try input.write(contentsOf: request)
            var line = Data()
            // Each reply is one JSON line, including escaped user newlines.
            while line.count <= 1024 * 1024 {
                let chunk = output.availableData
                if chunk.isEmpty {
                    child.waitUntilExit()
                    let reason = child.terminationReason == .uncaughtSignal ? "signal" : "status"
                    return Reply(text: "PCC console exited with \(reason) \(child.terminationStatus). Variables were reset.\n",
                                 status: 1)
                }
                line.append(chunk)
                if line.last == 10 {
                    return try JSONDecoder().decode(Reply.self, from: line)
                }
            }
        } catch {}
        return Reply(text: "PCC console communication failed. Variables were reset.\n", status: 3)
    }

    func run(_ source: String, seconds: Int, paths: [String],
             completion: @escaping (String, Int64) -> Void) throws {
        guard timeout == nil, source.utf8.count <= 1048576 else { throw CocoaError(.fileWriteFileExists) }
        if self.paths != paths || process?.isRunning != true {
            close()
            try start(paths: paths)
        }
        guard let child = process, let input, let output else { throw CocoaError(.fileReadUnknown) }
        var request = try JSONEncoder().encode(source)
        request.append(10)
        stopped = false
        timeout = Task { [weak self, weak child] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self, self.process === child else { return }
            self.stop()
        }
        let message = request
        Task { [weak self] in
            let reply = await Task.detached(priority: .userInitiated) {
                Self.exchange(message, input: input, output: output, child: child)
            }.value
            guard let self, self.process === child else { return }
            self.timeout?.cancel()
            self.timeout = nil
            if self.stopped {
                self.close()
                completion("PCC console stopped. Variables were reset.\n", 2)
            } else if reply.status == 3 || !child.isRunning {
                self.close()
                completion(reply.text, 1)
            } else {
                completion(reply.text, reply.status)
            }
        }
    }

    func stop() {
        guard timeout != nil, let child = process, child.isRunning else { return }
        stopped = true
        _ = Darwin.kill(child.processIdentifier, SIGKILL)
    }

    func close() {
        let busy = timeout != nil
        timeout?.cancel()
        timeout = nil
        if let child = process, child.isRunning {
            if busy { _ = Darwin.kill(child.processIdentifier, SIGKILL) }
            else { try? input?.close() }
        }
        process = nil
        input = nil
        output = nil
        paths = []
    }
}
#endif
