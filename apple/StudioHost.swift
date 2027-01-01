import SwiftUI

@MainActor
@_cdecl("studio_start")
public func studioStart(_ unused: UnsafeMutableRawPointer?) -> Int32 {
    let model = StudioModel()
    let view = StudioView(model: model)
    let owner = AppleApplication(view, size: CGSize(width: 1160, height: 765),
                                 minimum: CGSize(width: 660, height: 555),
                                 save: { model.save() }, shutdown: { model.shutdown() })
    model.host = owner
    owner.openURL = { model.receive($0) }
    #if os(macOS)
    let root = WindowContent(view)
    root.restorationID = "PCCStudio.workspace"
    if Bundle.main.url(forResource: "main", withExtension: "py") == nil {
        root.commands = [
            AppAction(id: "open", title: "Open File…", menu: "File", shortcut: "cmd+o",
                      toolbar: false, context: false, enabled: true),
            AppAction(id: "folder", title: "Open Folder…", menu: "File", shortcut: "cmd+shift+o",
                      toolbar: false, context: false, enabled: true),
            AppAction(id: "sidebar", title: "Toggle Sidebar", menu: "View", shortcut: "cmd+0",
                      toolbar: false, context: false, enabled: true),
            AppAction(id: "console", title: "Toggle Console", menu: "View", shortcut: "cmd+shift+y",
                      toolbar: false, context: false, enabled: true),
            AppAction(id: "join", title: "Join Editor Panes", menu: "View", shortcut: "",
                      toolbar: false, context: false, enabled: true),
            AppAction(id: "new", title: "New Tab", menu: "File", shortcut: "cmd+t",
                      toolbar: false, context: false, enabled: true),
            AppAction(id: "close", title: "Close Tab", menu: "File", shortcut: "cmd+shift+w",
                      toolbar: false, context: false, enabled: true),
            AppAction(id: "prev", title: "Previous Tab", menu: "Window", shortcut: "cmd+shift+[",
                      toolbar: false, context: false, enabled: true),
            AppAction(id: "next", title: "Next Tab", menu: "Window", shortcut: "cmd+shift+]",
                      toolbar: false, context: false, enabled: true),
        ]
        root.invoke = { action in
            if action == "sidebar" { model.sidebar.toggle(); return }
            if action == "console" { model.consoleOpen.toggle(); return }
            guard !model.running else { return }
            switch action {
            case "open": model.showFilePicker = true
            case "folder": model.showProjectPicker = true
            case "join": model.join()
            case "new": model.add()
            case "close": if !model.example { model.closeTab(model.name) }
            case "prev": model.cycle(-1)
            case "next": model.cycle(1)
            default: break
            }
        }
    }
    owner.firstWindow = root
    owner.makeScene = { file in
        guard let state = model.documents[file] else { return nil }
        let content = WindowContent(DetachedEditor(model: model, file: file, state: state)) {
            model.dock(file)
        }
        content.title = file
        content.belongsToMain = true
        content.preferredSize = CGSize(width: 720, height: 560)
        content.restorationID = "PCCStudio.document"
        return content
    }
    #endif
    return owner.run()
}
