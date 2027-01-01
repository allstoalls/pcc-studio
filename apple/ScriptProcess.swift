#if os(macOS)
import Foundation
import Darwin
import ImageIO

// Ordinary Run gets a private process. Console and debugger requests need
// the persistent bridge. Neither mode grants isolation from the user's files.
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
#endif
