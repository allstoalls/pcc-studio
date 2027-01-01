import Foundation

// This queue has one outstanding message. A request is owned by the queue
// until finish takes its byte snapshot. A late stop cannot cancel a future run.
final class StudioBridge: @unchecked Sendable {
    static let shared = StudioBridge()
    private let condition = NSCondition()
    private var pending: UnsafeMutableRawPointer?
    private var active: UnsafeMutableRawPointer?
    private var stopped = false
    private var closed = false
    private var stops = Set<Int>()
    private var waiting = false
    private var step = false
    private var deadline = Double.infinity
    private var pauseHandler: ((Int, String) -> Void)?
    private var completion: ((Data, Int64) -> Void)?
    static let capacity = 160 * 1024

    func submit(_ source: String, mode: Int64, seconds: Int = 60,
                done: @escaping (Data, Int64) -> Void) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        guard !closed, pending == nil, active == nil, source.utf8.count <= 1024 * 1024 else { return false }
        let count = source.utf8.count
        let memory = UnsafeMutableRawPointer.allocate(byteCount: 48 + Self.capacity + count + 1, alignment: 8)
        let text = memory.advanced(by: 48 + Self.capacity)
        source.utf8CString.withUnsafeBytes { text.copyMemory(from: $0.baseAddress!, byteCount: count + 1) }
        memory.storeBytes(of: text, as: UnsafeMutableRawPointer.self)
        memory.storeBytes(of: Int64(count), toByteOffset: 8, as: Int64.self)
        memory.storeBytes(of: mode, toByteOffset: 16, as: Int64.self)
        memory.storeBytes(of: Int64(Self.capacity), toByteOffset: 24, as: Int64.self)
        memory.storeBytes(of: Int64(0), toByteOffset: 32, as: Int64.self)
        memory.storeBytes(of: Int64(3), toByteOffset: 40, as: Int64.self)
        pending = memory
        completion = done
        stopped = false
        deadline = ProcessInfo.processInfo.systemUptime + Double(seconds)
        condition.signal()
        return true
    }

    func receive() -> UnsafeMutableRawPointer? {
        condition.lock()
        defer { condition.unlock() }
        while pending == nil && !closed { condition.wait() }
        guard !closed else { return nil }
        active = pending
        pending = nil
        return active
    }

    func finish(_ memory: UnsafeMutableRawPointer) {
        condition.lock()
        guard active == memory else { condition.unlock(); return }
        let count = memory.load(fromByteOffset: 32, as: Int64.self)
        let status = memory.load(fromByteOffset: 40, as: Int64.self)
        let data = count > 0 && count <= Self.capacity
            ? Data(bytes: memory.advanced(by: 48), count: Int(count)) : Data()
        let done = closed ? nil : completion
        active = nil
        completion = nil
        memory.deallocate()
        condition.unlock()
        if let done { DispatchQueue.main.async { done(data, status) } }
    }

    func cancel() {
        condition.lock()
        stopped = true
        waiting = false
        condition.broadcast()
        condition.unlock()
    }

    func configure(_ breakpoints: Set<Int>, onPause: @escaping (Int, String) -> Void) {
        condition.lock()
        stops = breakpoints
        step = stops.isEmpty
        pauseHandler = onPause
        condition.unlock()
    }

    func resume(singleStep: Bool) {
        condition.lock()
        step = singleStep
        waiting = false
        condition.broadcast()
        condition.unlock()
    }

    func debug(_ line: Int, _ address: Int, _ length: Int) -> Int {
        condition.lock()
        defer { condition.unlock() }
        if closed || stopped { return -1 }
        if length == -1 { return step || stops.contains(line) ? 1 : 0 }
        guard length >= 0, length <= 262144, let handler = pauseHandler else { return -1 }
        var text = ""
        if length > 0 {
            guard let buffer = UnsafeRawPointer(bitPattern: address) else { return -1 }
            text = String(decoding: UnsafeRawBufferPointer(start: buffer, count: length), as: UTF8.self)
        }
        waiting = true
        let suspended = ProcessInfo.processInfo.systemUptime
        let snapshot = text
        DispatchQueue.main.async { handler(line, snapshot) }
        while waiting && !closed && !stopped { condition.wait() }
        deadline += ProcessInfo.processInfo.systemUptime - suspended
        return closed || stopped ? -1 : 0
    }

    func cancelled() -> Bool {
        condition.lock()
        defer { condition.unlock() }
        return stopped || (!waiting && ProcessInfo.processInfo.systemUptime >= deadline)
    }

    func close() {
        condition.lock()
        closed = true
        stopped = true
        waiting = false
        pauseHandler = nil
        pending?.deallocate()
        pending = nil
        completion = nil
        condition.broadcast()
        condition.unlock()
    }
}

@_cdecl("studio_receive")
public func studioReceive(_ unused: UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer? {
    StudioBridge.shared.receive()
}

@_cdecl("studio_finish")
public func studioFinish(_ message: UnsafeMutableRawPointer) {
    StudioBridge.shared.finish(message)
}

@_cdecl("studio_cancelled")
public func studioCancelled(_ unused: UnsafeMutableRawPointer?) -> Int32 {
    StudioBridge.shared.cancelled() ? 1 : 0
}

@_cdecl("studio_debug")
public func studioDebug(_ line: Int, _ address: Int, _ length: Int) -> Int {
    StudioBridge.shared.debug(line, address, length)
}
