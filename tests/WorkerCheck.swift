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
        let native = "_studio_native.pcc3-pcc_native-macosx_12_0_arm64.so"
        for name in [native, "_studio_foreign.cpython-315-darwin.so",
                     "_studio_wrong.pcc3-pcc_native-macosx_12_0_x86_64.so"] {
            try Data().write(to: library.appendingPathComponent(name))
        }
        try await check("""
            import sys, os, difflib, collections.abc, typing, atexit
            import importlib.util
            from importlib.machinery import PathFinder
            spec = PathFinder.find_spec("_studio_native", sys.path)
            assert spec is not None and spec.origin.endswith("/\(native)")
            assert importlib.util.find_spec("_studio_wrong") is None
            assert importlib.util.find_spec("_studio_foreign") is None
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
        let terminal = ConsoleProcess(executable: executable)
        defer { terminal.close() }
        func submit(_ text: String, _ expected: Int64, _ output: String, paths: [String] = [],
                    seconds: Int = 10) async throws {
            let (result, code): (String, Int64) = try await withCheckedThrowingContinuation { continuation in
                do {
                    try terminal.run(text, seconds: seconds, paths: paths) { result, code in
                        continuation.resume(returning: (result, code))
                    }
                } catch { continuation.resume(throwing: error) }
            }
            guard code == expected && (output.isEmpty || result.contains(output)) else {
                print("Unexpected console result", code, result.prefix(500))
                exit(1)
            }
        }
        try await submit("n = 41", 0, "")
        try await submit("n + 1", 0, "42")
        try await submit("raise ValueError('not fatal')", 1, "not fatal")
        try await submit("print('世界', n)", 0, "世界 41")
        try await submit("import os; os._exit(23)", 1, "status 23")
        try await submit("n", 1, "NameError")
        try await submit("import time; time.sleep(30)", 2, "reset", seconds: 1)
        try await submit("2 + 3", 0, "5")
        try await submit("n = 12", 0, "")
        try await submit("n", 1, "NameError", paths: [library.path])
        try await submit("import worker_fixture", 0, "", paths: [library.path])
        try await submit("worker_fixture.times(21)", 0, "42", paths: [library.path])
        terminal.close()
        print("PCC worker, console, image transport and recovery checks passed")
        if CommandLine.arguments.count > 2 {
            try await check("""
                class Token:
                    cached = None
                    def __new__(cls):
                        if cls.cached is None:
                            cls.cached = super().__new__(cls)
                        return cls.cached
                print(Token() is Token())
                """, 0, "True")
            print("Dynamic super().__new__ check passed")
            let args = Array(CommandLine.arguments.dropFirst(2))
            if args == ["--super"] { return }
            let onlyNumPy = args[0] == "--numpy"
            let sites = onlyNumPy ? Array(args.dropFirst()) : args
            guard !sites.isEmpty, sites.allSatisfy({ $0.hasPrefix("/") }) else {
                print("Supply absolute package directories")
                exit(2)
            }
            try await check("""
                import numpy as np
                assert np.__version__ == "2.4.4", np.__version__
                assert (np.arange(5) ** 2).tolist() == [0, 1, 4, 9, 16]
                dates = np.arange("2026-01-01", "2026-01-03", dtype="datetime64[D]")
                assert str(dates[1]) == "2026-01-02"
                assert np.fft.fft([1., 0., 0., 0.]).tolist() == [1 + 0j] * 4
                assert np.random.default_rng(42).integers(10, size=4).tolist() == [0, 7, 6, 4]
                answer = np.linalg.solve(np.array([[2., 0.], [0., 4.]]), np.array([6., 8.]))
                assert answer.tolist() == [3.0, 2.0]
                print("Array", (np.array([1, 2, 3]) + 1).tolist())
                """, 0, "Array [2, 3, 4]", limit: 60, extraPaths: sites)
            try await submit("import numpy as np", 0, "", paths: sites, seconds: 60)
            try await submit("np.__version__", 0, "2.4.4", paths: sites)
            try await submit("(np.arange(5) ** 2).tolist()", 0, "[0, 1, 4, 9, 16]", paths: sites)
            try await submit("np.arange(5) ** 2", 0, "array([ 0,  1,  4,  9, 16])", paths: sites)
            print("NumPy 2.4.4 worker and persistent console checks passed")
            if onlyNumPy { return }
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
                """, 0, "Plotted 2.4.4", limit: 60, extraPaths: sites)
            precondition(worker.figure != nil)
            print("NumPy and Matplotlib worker check passed")
        }
    }
}
