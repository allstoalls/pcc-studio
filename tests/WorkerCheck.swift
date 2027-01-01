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
                   limit: Int = 10, extraPaths: [String] = []) async throws {
            let (result, status): (String, Int64) = try await withCheckedThrowingContinuation { continuation in
                do {
                    try worker.run(text, seconds: limit, paths: [library.path] + extraPaths) { result, status in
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
        try await check("""
            import sys, os, difflib, collections.abc, typing, atexit
            print(sys.implementation.name, os.environ.get("MPLBACKEND"))
            """, 0, "pcc Agg")
        let png = Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
        let literal = png.map { String($0) }.joined(separator: ",")
        let save = "with open('figure.png', 'wb') as f:\n    f.write(bytes([" + literal + "]))"
        try await check(save, 0, "")
        precondition(worker.figure == png)
        try await check("with open('figure.png', 'wb') as f:\n    f.write(b'broken')", 0, "")
        precondition(worker.figure == nil)
        try await check(save + "\nraise ValueError('failed plot')", 1, "failed plot")
        precondition(worker.figure == nil)
        let original = library.appendingPathComponent("original.png")
        try png.write(to: original)
        try FileManager.default.createSymbolicLink(at: library.appendingPathComponent("figure.png"),
                                                   withDestinationURL: original)
        precondition(ScriptProcess.readFigure(in: library) == nil)
        try await check("x = 1\nraise ValueError('test')", 1, "line 2")
        try await check("import time\ntime.sleep(45)", 2, "", stop: true)
        try await check("while True:\n    pass", 2, "", limit: 1)
        try await check("print('recovered')", 0, "recovered")
        precondition(worker.figure == nil)
        print("PCC worker, image transport and recovery checks passed")
        if CommandLine.arguments.count > 2 {
            let site = CommandLine.arguments[2]
            try await check("""
                import sys
                assert sys.implementation.name == "pcc"
                import numpy as np
                assert np.__version__ == "2.4.4", np.__version__
                import matplotlib.pyplot as plt
                x = np.array([1, 2, 3])
                plt.plot(x, x * x)
                plt.savefig("figure.png")
                print("Plotted", np.__version__)
                """, 0, "Plotted 2.4.4", limit: 60, extraPaths: [site])
            precondition(worker.figure != nil)
            print("NumPy and Matplotlib worker check passed")
        }
    }
}
