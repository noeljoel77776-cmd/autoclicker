import AppKit
import ApplicationServices
import CoreGraphics

// MARK: - Shared input helpers

enum MouseButton: Int, CaseIterable, Identifiable, Codable {
    case left = 0, right = 1, middle = 2
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .left: return "Left"
        case .middle: return "Middle"
        case .right: return "Right"
        }
    }
    var cg: CGMouseButton { CGMouseButton(rawValue: UInt32(rawValue)) ?? .left }
    var downType: CGEventType {
        switch self { case .left: return .leftMouseDown; case .right: return .rightMouseDown; case .middle: return .otherMouseDown }
    }
    var upType: CGEventType {
        switch self { case .left: return .leftMouseUp; case .right: return .rightMouseUp; case .middle: return .otherMouseUp }
    }
    /// Order shown in the segmented control.
    static var displayOrder: [MouseButton] { [.left, .middle, .right] }
}

enum ClickType: Int, CaseIterable, Identifiable, Codable {
    case single = 1, double = 2
    var id: Int { rawValue }
    var title: String { self == .single ? "Single" : "Double" }
}

enum Input {
    static func source() -> CGEventSource? { CGEventSource(stateID: .hidSystemState) }

    static var cursorLocation: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    static func click(at point: CGPoint, button: MouseButton, type: ClickType) {
        let src = source()
        for i in 1...type.rawValue {
            let down = CGEvent(mouseEventSource: src, mouseType: button.downType, mouseCursorPosition: point, mouseButton: button.cg)
            down?.setIntegerValueField(.mouseEventClickState, value: Int64(i))
            down?.post(tap: .cghidEventTap)
            let up = CGEvent(mouseEventSource: src, mouseType: button.upType, mouseCursorPosition: point, mouseButton: button.cg)
            up?.setIntegerValueField(.mouseEventClickState, value: Int64(i))
            up?.post(tap: .cghidEventTap)
        }
    }

    // MARK: Permissions

    static func hasAccessibility(prompt: Bool) -> Bool {
        if !prompt { return AXIsProcessTrusted() }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func hasInputMonitoring(prompt: Bool) -> Bool {
        if CGPreflightListenEventAccess() { return true }
        if prompt { return CGRequestListenEventAccess() }
        return false
    }
}

/// Small helper that runs a loop on a background queue and can be stopped from any thread.
class StoppableWorker {
    private let lock = NSLock()
    private var _stopped = false
    let queue: DispatchQueue

    init(label: String) { queue = DispatchQueue(label: label, qos: .userInteractive) }

    var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return _stopped }
    func resetStop() { lock.lock(); _stopped = false; lock.unlock() }
    func stop() { lock.lock(); _stopped = true; lock.unlock() }

    /// Sleeps in short slices so a stop request is honoured quickly. Returns false if stopped.
    func wait(_ seconds: Double) -> Bool {
        var remaining = seconds
        while remaining > 0 {
            if isStopped { return false }
            let chunk = min(remaining, 0.01)
            Thread.sleep(forTimeInterval: chunk)
            remaining -= chunk
        }
        return !isStopped
    }
}
