import SwiftUI

@MainActor
@_cdecl("studio_start")
public func studioStart(_ unused: UnsafeMutableRawPointer?) -> Int32 {
    let model = StudioModel()
    return AppleApplication(StudioView(model: model),
                            size: CGSize(width: 1160, height: 765),
                            minimum: CGSize(width: 660, height: 555),
                            save: { model.save() },
                            shutdown: { StudioBridge.shared.close() }).run()
}
