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
        precondition(window.makeFirstResponder(view))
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
        print("Studio native selection, scrolling, undo, split, restoration, routing and conflict passed")
    }
}
