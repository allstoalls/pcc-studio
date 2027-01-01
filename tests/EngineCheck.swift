import Foundation

// A command-line host for the real compiled Python worker, built only for tests.
@_cdecl("studio_start")
public func startCheck(_ unused: UnsafeMutableRawPointer?) -> Int32 {
    let host = StudioBridge.shared
    var tree = MountedSurface()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try "value = [42]\n".write(to: folder.appendingPathComponent("studio_fixture.py"),
                                   atomically: true, encoding: .utf8)
    } catch { return 9 }
    func project(_ source: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["source": source, "paths": [folder.path]])
        return String(decoding: data, as: UTF8.self)
    }
    let cases: [(Int64, String, String, Int64)] = [
        (0, "print('世界', 6 * 7)", "世界 42\n", 0),
        (1, "x = [21]", "", 0),
        (1, "x[0] * 2", "42\n", 0),
        (1, "x[0] * 2", "42\n", 0),
        (0, "raise ValueError('caught')", "File \"main.py\", line 1\nValueError: caught\n", 1),
        (0, "while True:\n    pass", "", 2),
        (2, "", "", 0),
        (3, "a = 14\nb = 3\nprint(a * b)", "42\n", 0),
        (0, "print('recovered')", "recovered\n", 0),
        (4, "raise ValueError(9)", "", 0),
        (16, project("import studio_fixture as f\nprint(f.value)"), "[42]\n", 0),
        (17, project("import studio_fixture as f; f.value.append(3)"), "", 0),
        (17, project("f.value"), "[42, 3]\n", 0),
        (16, project("import studio_fixture as f\nprint(f.value)"), "[42]\n", 0)
    ]
    var lines: [Int] = []
    host.configure([2]) { line, snapshot in
        lines.append(line)
        guard snapshot.contains("a = 14") else { exit(7) }
        host.resume(singleStep: line == 2)
    }
    func check(_ index: Int) {
        if index == cases.count {
            guard lines == [2, 3] else { exit(8) }
            host.close()
            try? FileManager.default.removeItem(at: folder)
            NSLog("Studio engine checks passed")
            exit(0)
        }
        let (mode, source, expected, result) = cases[index]
        NSLog("Submitting case %d", index)
        let ok = host.submit(source, mode: mode) { data, status in
            do { try tree.apply(data) } catch { NSLog("Invalid response %@", String(describing: error)); exit(1) }
            guard status == result, tree.consoleText == expected else {
                NSLog("Wrong response %lld %@", status, tree.consoleText)
                exit(2)
            }
            check(index + 1)
        }
        if !ok { exit(3) }
        if result == 2 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { host.cancel() }
        }
    }
    check(0)
    DispatchQueue.main.asyncAfter(deadline: .now() + 18) { exit(4) }
    dispatchMain()
}
