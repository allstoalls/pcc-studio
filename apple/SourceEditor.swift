import SwiftUI
#if os(macOS)
import AppKit
private typealias EditorColor = NSColor
private typealias EditorFont = NSFont
#else
import UIKit
private typealias EditorColor = UIColor
private typealias EditorFont = UIFont
#endif

enum PythonText {
    static let words = "and as assert async await break class continue def del elif else except False finally for from global if import in is lambda None nonlocal not or pass raise return True try while with yield".components(separatedBy: " ")
    static let builtins = "abs all any bool bytes dict enumerate filter float input int len list map max min open print range repr reversed round set sorted str sum tuple type zip".components(separatedBy: " ")
    static let tokens = try! NSRegularExpression(pattern: #"(#[^\n]*)|("(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')|\b([0-9]+(?:\.[0-9]+)?)\b|\b([a-zA-Z_]\w*)\b"#)

    static func outline(_ text: String) -> [(name: String, line: Int)] {
        var symbols: [(String, Int)] = []
        for (i, row) in text.components(separatedBy: "\n").enumerated() {
            let parts = row.trimmingCharacters(in: .whitespaces).split(whereSeparator: { " (:".contains($0) })
            let index = parts.first == "async" ? 1 : 0
            if parts.count > index + 1 && ["def", "class"].contains(parts[index]) {
                symbols.append((String(parts[index + 1]), i + 1))
            }
        }
        return symbols
    }

    static func lineRange(_ number: Int, in text: String) -> NSRange {
        let ns = text as NSString
        var pos = 0
        for _ in 1..<max(1, number) {
            if pos >= ns.length { break }
            pos = NSMaxRange(ns.lineRange(for: NSRange(location: pos, length: 0)))
        }
        return ns.lineRange(for: NSRange(location: pos, length: 0))
    }

    static func suggestions(_ text: String, _ selection: NSRange, symbols: [String]) -> (String, [String]) {
        guard selection.length == 0, selection.location <= text.utf16.count else { return ("", []) }
        let head = (text as NSString).substring(to: selection.location)
        let prefix = String(head.reversed().prefix(while: { $0.isLetter || $0.isNumber || $0 == "_" }).reversed())
        if prefix.isEmpty { return ("", []) }
        let choices = Set(words + builtins + outline(text).map(\.name) + symbols)
        return (prefix, Array(choices.filter { $0 != prefix && $0.hasPrefix(prefix) }.sorted().prefix(5)))
    }
}

private func colorize(_ storage: NSTextStorage) {
    let range = NSRange(location: 0, length: storage.length)
    let source = storage.string
    let style = NSMutableParagraphStyle()
    style.minimumLineHeight = 23
    style.maximumLineHeight = 23
    style.lineBreakMode = .byClipping
    storage.beginEditing()
    storage.setAttributes([.font: EditorFont.monospacedSystemFont(ofSize: 15, weight: .regular),
                           .foregroundColor: EditorColor(white: 0.91, alpha: 1), .paragraphStyle: style], range: range)
    if range.length < 200000 {
        PythonText.tokens.enumerateMatches(in: source, range: range) { match, _, _ in
            guard let match else { return }
            let word = (source as NSString).substring(with: match.range)
            let color: EditorColor
            if match.range(at: 1).location != NSNotFound { color = .systemGray }
            else if match.range(at: 2).location != NSNotFound { color = .systemMint }
            else if match.range(at: 3).location != NSNotFound { color = .systemOrange }
            else if PythonText.words.contains(word) { color = EditorColor(red: 0.81, green: 0.66, blue: 1, alpha: 1) }
            else if PythonText.builtins.contains(word) { color = .systemCyan }
            else { return }
            storage.addAttribute(.foregroundColor, value: color, range: match.range)
        }
    }
    storage.endEditing()
}

@MainActor
private final class EditorState: NSObject, ObservableObject {
    @Published var selection = NSRange(location: 0, length: 0)
    @Published var offset: CGFloat = 0
    var onChange: (String) -> Void = { _ in }
    var updating = false
    #if os(macOS)
    weak var view: NSTextView?
    #else
    weak var view: UITextView?
    #endif
    func select(_ range: NSRange) {
        guard let view, NSMaxRange(range) <= view.attributedStringLength else { return }
        #if os(macOS)
        view.window?.makeFirstResponder(view)
        view.setSelectedRange(range)
        #else
        view.becomeFirstResponder()
        view.selectedRange = range
        #endif
        view.scrollRangeToVisible(range)
        selection = range
    }
    func change(_ range: NSRange, _ text: String) {
        guard let view, NSMaxRange(range) <= view.attributedStringLength else { return }
        select(range)
        #if os(macOS)
        view.insertText(text, replacementRange: range)
        #else
        view.insertText(text)
        #endif
    }
}

#if os(macOS)
private extension NSTextView {
    var attributedStringLength: Int { (string as NSString).length }
}
extension EditorState: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) {
        guard !updating, let view, !view.hasMarkedText(), let storage = view.textStorage else { return }
        updating = true
        colorize(storage)
        onChange(view.string)
        selection = view.selectedRange()
        updating = false
    }
    func textViewDidChangeSelection(_ notification: Notification) {
        if !updating, let view, !view.hasMarkedText() { selection = view.selectedRange() }
    }
    @objc func scrolled(_ notification: Notification) {
        if !updating, let clip = notification.object as? NSClipView { offset = clip.bounds.origin.y }
    }
    func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertTab(_:)) {
            view.insertText("    ", replacementRange: view.selectedRange())
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            let text = (view.string as NSString).substring(to: view.selectedRange().location)
            let line = text.components(separatedBy: "\n").last ?? ""
            let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
            view.insertText("\n" + indent + (line.trimmingCharacters(in: .whitespaces).hasSuffix(":") ? "    " : ""),
                            replacementRange: view.selectedRange())
            return true
        }
        return false
    }
}

private struct NativeEditor: NSViewRepresentable {
    @ObservedObject var model: StudioModel
    let state: EditorState
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let view = scroll.documentView as! NSTextView
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isHorizontallyResizable = true
        view.maxSize = NSSize(width: 1e7, height: 1e7)
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = view.maxSize
        view.textContainerInset = NSSize(width: 6, height: 12)
        view.font = .monospacedSystemFont(ofSize: 15, weight: .regular)
        view.insertionPointColor = .white
        view.drawsBackground = false
        view.setAccessibilityLabel("Python source")
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(state, selector: #selector(EditorState.scrolled(_:)),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        state.view = view
        state.onChange = { [weak model] value in model?.edit(value) }
        view.delegate = state
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = state.view else { return }
        view.isEditable = !model.running
        if !state.updating, !view.hasMarkedText(), view.string != model.source {
            state.updating = true
            view.string = model.source
            if let storage = view.textStorage { colorize(storage) }
            view.undoManager?.removeAllActions()
            state.updating = false
        }
    }
}
#else
private extension UITextView {
    var attributedStringLength: Int { textStorage.length }
}
extension EditorState: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        guard !updating && textView.markedTextRange == nil else { return }
        updating = true
        let cursor = textView.selectedRange
        colorize(textView.textStorage)
        textView.selectedRange = cursor
        onChange(textView.text)
        updating = false
    }
    func textViewDidChangeSelection(_ textView: UITextView) {
        if !updating { selection = textView.selectedRange }
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if !updating { offset = scrollView.contentOffset.y }
    }
}
private struct NativeEditor: UIViewRepresentable {
    @ObservedObject var model: StudioModel
    let state: EditorState
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.textColor = .white
        view.tintColor = .systemMint
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.font = .monospacedSystemFont(ofSize: 15, weight: .regular)
        view.textContainerInset = UIEdgeInsets(top: 12, left: 5, bottom: 12, right: 5)
        view.textContainer.widthTracksTextView = false
        view.textContainer.size = CGSize(width: 100000, height: 10000000)
        view.accessibilityLabel = "Python source"
        view.keyboardAppearance = .dark
        view.delegate = state
        state.view = view
        state.onChange = { [weak model] value in model?.edit(value) }
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        view.isEditable = !model.running
        if !state.updating && view.markedTextRange == nil && view.text != model.source {
            state.updating = true
            view.text = model.source
            colorize(view.textStorage)
            state.updating = false
        }
    }
}
#endif

struct SourceEditor: View {
    @ObservedObject var model: StudioModel
    @Binding var finding: Bool
    @StateObject private var state = EditorState()
    @State private var query = ""
    @State private var replacement = ""
    @State private var noMatch = false
    @State private var symbols = false
    private var text: NSString { model.source as NSString }

    private func go(_ line: Int) {
        state.select(PythonText.lineRange(line, in: model.source))
    }
    private func next() {
        guard !query.isEmpty else { return }
        let offset = min(text.length, NSMaxRange(state.selection))
        var hit = text.range(of: query, options: [], range: NSRange(location: offset, length: text.length - offset))
        if hit.location == NSNotFound { hit = text.range(of: query) }
        noMatch = hit.location == NSNotFound
        if !noMatch { state.select(hit) }
    }
    private var tools: some View {
        HStack {
            Menu("Outline") {
                ForEach(PythonText.outline(model.source), id: \.line) { item in
                    Button(item.name + "  ·  " + String(item.line)) { go(item.line) }
                }
            }.fixedSize()
            Button {
                if model.save() { symbols = true }
            } label: {
                Image(systemName: "scope")
            }.accessibilityLabel("Project definitions, references and rename")
                .keyboardShortcut("t", modifiers: [.command, .shift]).disabled(model.running)
            Spacer()
            Text("Ln \(model.cursor)").font(.caption.monospacedDigit())
            Button("Find", systemImage: "magnifyingglass") { finding.toggle() }.keyboardShortcut("f")
            #if os(iOS)
            Button("Done") { state.view?.resignFirstResponder() }
            #endif
        }.padding(.horizontal, 12).frame(height: 39)
    }
    private var gutter: some View {
        GeometryReader { geo in
            let total = model.source.components(separatedBy: "\n").count
            let first = max(1, Int(state.offset / 23))
            let last = max(first, min(total + 1, first + Int(geo.size.height / 23) + 4))
            ForEach(first..<last, id: \.self) { line in
                Button {
                    if model.breakpoints.contains(line) { model.breakpoints.remove(line) }
                    else { model.breakpoints.insert(line) }
                } label: {
                    HStack(spacing: 4) {
                        Circle().fill(model.breakpoints.contains(line) ? Color.red : Color.clear).frame(width: 9, height: 9)
                        Text(String(line)).font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(model.pausedLine == line ? .yellow : (model.errorLine == line ? .red : .gray))
                    }.frame(width: 42, height: 23, alignment: .trailing).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(model.running)
                    .accessibilityLabel("Breakpoint at line \(line)")
                    .offset(y: 12 + CGFloat(line - 1) * 23 - state.offset)
            }
        }.frame(width: 46).clipped()
    }
    var body: some View {
        VStack(spacing: 0) {
            tools
            if let diagnostic = model.diagnostic, let line = model.diagnosticLine {
                Button { go(line) } label: {
                    Label("Line \(line)  ·  " + diagnostic, systemImage: "exclamationmark.triangle")
                        .font(.caption).lineLimit(2)
                }.buttonStyle(.plain).foregroundStyle(.orange).padding(6)
            }
            if finding {
                HStack {
                    TextField("Find", text: $query).onSubmit(next)
                    Button("Next") { next() }
                    TextField("Replace", text: $replacement)
                    Button("All") {
                        let range = NSRange(location: 0, length: text.length)
                        state.change(range, model.source.replacingOccurrences(of: query, with: replacement))
                    }.disabled(model.running || query.isEmpty)
                    if noMatch { Text("No match").font(.caption) }
                }.padding(8)
            }
            HStack(spacing: 0) { gutter; NativeEditor(model: model, state: state) }
                .background(Color(red: 0.085, green: 0.102, blue: 0.165))
            let suggestions = PythonText.suggestions(model.source, state.selection, symbols: model.index.symbols)
            if !suggestions.1.isEmpty && !model.running {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(suggestions.1, id: \.self) { word in
                            Button(word) { state.change(state.selection, String(word.dropFirst(suggestions.0.count))) }
                        }
                    }.padding(6)
                }.frame(height: 40)
            }
        }.environment(\.colorScheme, .dark).background(Color(red: 0.12, green: 0.14, blue: 0.22))
            .sheet(isPresented: $symbols) {
                let range = state.selection
                let word = NSMaxRange(range) <= text.length && range.length < 128 ? text.substring(with: range) : ""
                ProjectTools(model: model, query: ProjectIndex.valid(word) ? word : "")
            }
            .onChange(of: model.source, initial: true) { _, _ in model.scheduleCheck() }
            .onChange(of: state.selection) { _, selection in
                model.cursor = text.substring(to: min(selection.location, text.length)).components(separatedBy: "\n").count
            }
            .onChange(of: model.jumpLine, initial: true) { _, next in
                if let next { go(next); model.jumpLine = nil }
            }
    }
}
