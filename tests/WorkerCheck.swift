import Foundation

// Run against the actual arm64 Studio executable, outside the user workspace.
@main
struct WorkerCheck {
    @MainActor static func main() async throws {
        let executable = URL(fileURLWithPath: CommandLine.arguments[1])
        let worker = ScriptProcess(executable: executable)
        let library = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: false)
        defer { worker.close(); try? FileManager.default.removeItem(at: library) }
        try "def times(n):\n    return n * 2\n".write(to: library.appendingPathComponent("worker_fixture.py"),
                                                        atomically: true, encoding: .utf8)
        func check(_ text: String, _ expected: Int64, _ output: String, stop: Bool = false,
                   limit: Int = 10) async throws {
            let (result, status): (String, Int64) = try await withCheckedThrowingContinuation { continuation in
                do {
                    try worker.run(text, seconds: limit, paths: [library.path]) { result, status in
                        continuation.resume(returning: (result, status))
                    }
                    if stop {
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(400))
                            worker.stop()
                        }
                    }
                } catch { continuation.resume(throwing: error) }
            }
            guard status == expected && (output.isEmpty || result.contains(output)) else {
                print("Unexpected worker result", status, result.prefix(500))
                exit(1)
            }
        }
        try await check("from worker_fixture import times\nprint('世界', times(21))", 0, "世界 42")
        try await check("x = 1\nraise ValueError('test')", 1, "line 2")
        try await check("import time\ntime.sleep(45)", 2, "", stop: true)
        try await check("while True:\n    pass", 2, "", limit: 1)
        try await check("print('recovered')", 0, "recovered")
        print("Five worker checks passed")
    }
}
