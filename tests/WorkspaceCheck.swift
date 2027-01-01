import AppKit
import SwiftUI

@main
@MainActor
struct WorkspaceCheck {
    static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let suite = "StudioQA-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = "first.py", b = "second.py"
        let initial = (0..<90).map { "print(\($0))" }.joined(separator: "\n")
        try initial.write(to: folder.appendingPathComponent(a), atomically: true, encoding: .utf8)
        try "print(2)".write(to: folder.appendingPathComponent(b), atomically: true, encoding: .utf8)
        defaults.set(a, forKey: "lastDocument")
        let model = StudioModel(directory: folder, defaults: defaults)
        model.open()
        precondition(model.name == a && model.source == initial && !model.running)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 620),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: EditorWorkspace(model: model, compact: false,
                                                           finding: .constant(false)))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        func render() {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            host.layoutSubtreeIfNeeded()
        }
        render()
        let first = model.editor
        let view = first.view!
        precondition(view is CodeTextView)
        precondition(window.makeFirstResponder(view))
        precondition(!view.isGrammarCheckingEnabled && !view.isContinuousSpellCheckingEnabled)
        precondition(!view.isAutomaticSpellingCorrectionEnabled && !view.isAutomaticTextCompletionEnabled)
        if #available(macOS 15.0, *) { precondition(view.writingToolsBehavior == .none) }
        let range = NSRange(location: 0, length: 5)
        view.insertText("echo", replacementRange: range)
        view.breakUndoCoalescing()
        let changed = model.source
        precondition(changed.hasPrefix("echo") && first.text == changed)
        precondition(view.undoManager === first.undo && first.undo.canUndo)
        let selected = NSRange(location: 357, length: 5)
        first.select(selected)
        view.enclosingScrollView!.contentView.scroll(to: NSPoint(x: 0, y: 620))
        render()
        let offset = view.enclosingScrollView!.contentView.bounds.minY
        precondition(offset > 0)
        model.choose(b)
        render()
        let second = model.editor
        precondition(second !== first && second.view?.string == "print(2)")
        second.view!.insertText("3", replacementRange: NSRange(location: 6, length: 1))
        second.view!.breakUndoCoalescing()
        precondition(model.source == "print(3)")
        precondition(second.undo.canUndo, "Second editor did not record an undo operation")
        model.choose(a)
        render()
        precondition(first === model.editor && first.view === view && view.string == changed)
        precondition(view.selectedRange() == selected, "Selection changed \(view.selectedRange())")
        let restoredY = view.enclosingScrollView!.contentView.bounds.minY
        precondition(abs(restoredY - offset) < 2, "Scroll changed \(offset) -> \(restoredY)")
        precondition(first.undo.canUndo && second.undo.canUndo, "Switch discarded undo history")
        precondition(window.makeFirstResponder(view))
        first.undo.undo()
        let immediate = String(view.string.prefix(10))
        render()
        precondition(model.source == initial && second.text == "print(3)" && second.undo.canUndo,
                     "Undo gave \(immediate), model \(model.source.prefix(10)), native \(view.string.prefix(10)), redo \(first.undo.canRedo)")
        precondition(model.save())
        let disk = try String(contentsOf: folder.appendingPathComponent(a), encoding: .utf8)
        precondition(disk == initial)
        first.undo.redo()
        precondition(model.source == changed && first.text == changed)
        first.undo.undo()
        precondition(model.move(b, second: true))
        render()
        precondition(model.layout.first.ids == [a] && model.layout.second.ids == [b])
        precondition(second.view?.window === window)
        second.view!.insertText("4", replacementRange: NSRange(location: 6, length: 1))
        precondition(second.text == "print(4)" && model.source == initial)
        model.layout.stacked = true
        model.layout.fraction = 0.65
        model.consoleRight = true
        precondition(model.save())
        let restored = StudioModel(directory: folder, defaults: defaults)
        restored.open()
        precondition(restored.layout == model.layout && restored.consoleRight)
        precondition(restored.documents[b]?.text == "print(4)" && !restored.running)
        precondition(!restored.receive(URL(string: "pccstudio://run?name=first.py")!))
        precondition(!restored.receive(URL(string: "pccstudio://open?name=..%2Ffirst.py")!))
        precondition(restored.receive(URL(string: "pccstudio://open?name=second.py")!))
        precondition(restored.name == b && restored.runs == 0)
        restored.join()
        precondition(restored.layout.selected == b && restored.layout.second.ids.isEmpty)
        restored.edit("unsaved")
        try "changed elsewhere".write(to: folder.appendingPathComponent(b), atomically: true, encoding: .utf8)
        precondition(!restored.save() && restored.source == "unsaved")
        let text = try String(contentsOf: folder.appendingPathComponent(b), encoding: .utf8)
        precondition(text == "changed elsewhere")
        window.close()
        try checkNavigation(folder: folder, defaults: defaults)
        print("Studio native selection, scrolling, undo, split, restoration, routing and conflict passed")
    }

    static func checkNavigation(folder: URL, defaults: UserDefaults) throws {
        let project = folder.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: project.appendingPathComponent("pkg"), withIntermediateDirectories: true)
        let nested = project.appendingPathComponent("pkg/deep/more", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try "pass".write(to: nested.appendingPathComponent("ignored_until_expanded.py"), atomically: true, encoding: .utf8)
        let main = "from pkg.mod import calculate\nprint(calculate(3))\n"
        let helper = "def calculate(n):\n    return n + 1\n"
        try main.write(to: project.appendingPathComponent("main.py"), atomically: true, encoding: .utf8)
        try helper.write(to: project.appendingPathComponent("pkg/mod.py"), atomically: true, encoding: .utf8)
        defaults.set("first.py", forKey: "lastDocument")
        let model = StudioModel(directory: folder, defaults: defaults)
        model.open()
        model.openProject(project)
        precondition(model.name == "main.py" && model.runs == 0)
        let position = (main as NSString).range(of: "calculate", options: .backwards)
        model.editor.selection = position
        model.definition()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        precondition(model.name == "pkg/mod.py" && model.backStack.last?.range == position)
        precondition(model.tree.loaded("") && !model.tree.loaded("pkg"))
        precondition(!model.files.contains("pkg/deep/more/ignored_until_expanded.py"))
        model.expand("pkg")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        precondition(model.tree.loaded("pkg") && !model.tree.loaded("pkg/deep"))
        precondition(model.tree.visible(["pkg"]).map(\.id).contains("pkg/deep"))
        precondition(model.pendingLocation?.range == (helper as NSString).range(of: "calculate"))
        model.editor.showIR = true
        model.jump(model.backStack.last!, direction: -1)
        precondition(model.name == "main.py" && !model.editor.showIR && model.forwardStack.count == 1)
        model.jump(model.forwardStack.last!, direction: 1)
        precondition(model.name == "pkg/mod.py" && model.forwardStack.isEmpty && model.runs == 0)
        model.openFile(folder.appendingPathComponent("second.py"))
        precondition(model.source == "changed elsewhere" && model.runs == 0)
        precondition(!FileManager.default.fileExists(atPath: project.appendingPathComponent("second.py").path))
        if let file = ProcessInfo.processInfo.environment["PCC_NAVIGATION_PROJECT"],
           let compiler = IRRequest.compiler() {
            let src = URL(fileURLWithPath: file).appendingPathComponent("pcc/__main__.py")
            let data = try String(contentsOf: src, encoding: .utf8)
            let ir = try IRRequest().compile(compiler, file: "pcc/__main__.py", source: data)
            precondition(ir.contains("define ") && ir.contains("_try_metadata_worker") &&
                         ir.contains("_start_compiler_workers"), String(ir.prefix(150)))
        }
    }
}
