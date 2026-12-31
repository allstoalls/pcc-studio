import Foundation

@main
struct TestBridge {
    static func main() {
        let bridge = StudioBridge()
        precondition(bridge.submit("é", mode: 1) { _, _ in })
        precondition(!bridge.submit("other", mode: 0) { _, _ in })
        let request = bridge.receive()!
        precondition(request.load(fromByteOffset: 8, as: Int64.self) == 2)
        bridge.cancel()
        precondition(bridge.cancelled())
        bridge.finish(request)
        precondition(bridge.submit("again", mode: 0) { _, _ in })
        precondition(!bridge.cancelled())
        bridge.close()
        precondition(bridge.receive() == nil)
    }
}
