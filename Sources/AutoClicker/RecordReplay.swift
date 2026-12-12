import AppKit
import CoreGraphics

/// One captured input event. Field names match the format saved by earlier versions
/// (UserDefaults key "recordedMacro"), so old recordings still load.
struct RecordedEvent: Codable {
    var type: UInt32          // CGEventType raw value
    var x: Double
    var y: Double
    var button: Int64
    var flags: UInt64         // CGEventFlags raw value
    var clickState: Int64
    var delay: Double         // seconds since the previous event
    var keyCode: Int64
    var scrollDeltaX: Double?
    var scrollDeltaY: Double?
    var scrollIsContinuous: Bool?

    var cgType: CGEventType? { CGEventType(rawValue: type) }
}

// MARK: - Modifier keys

/// The four modifiers that make up shortcuts, with their left/right key codes.
enum Modifier: CaseIterable {
    case command, shift, option, control

    var flag: CGEventFlags {
        switch self {
        case .command: return .maskCommand
        case .shift: return .maskShift
        case .option: return .maskAlternate
        case .control: return .maskControl
        }
    }
    var keyCodes: [Int64] {
        switch self {
        case .command: return [55, 54]
        case .shift: return [56, 60]
        case .option: return [58, 61]
        case .control: return [59, 62]
        }
    }
    var leftKeyCode: Int64 { keyCodes[0] }

    static func forKeyCode(_ code: Int64) -> Modifier? { allCases.first { $0.keyCodes.contains(code) } }

    static func modifiers(in flags: CGEventFlags) -> [Modifier] { allCases.filter { flags.contains($0.flag) } }
}

// MARK: - Recorder

final class RecorderEngine {
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private(set) var events: [RecordedEvent] = []
    private var lastTimestamp: CFAbsoluteTime = 0
    /// Mouse buttons whose "down" we recorded — ups/drags of other buttons are dropped
    /// (e.g. the mouse-up from clicking this app's own Record button).
    private var pressedButtons = Set<Int64>()
    private(set) var keyboardCaptured = false

    /// Hotkeys (F6–F9) plus Fn/Globe, so pressing Fn+F7 to stop doesn't end up in the recording.
    let excludedKeyCodes: Set<Int64> = [97, 98, 100, 101, 63, 179]

    var onCountChange: ((Int) -> Void)?

    var isRecording: Bool { tap != nil }

    /// Starts capturing. Returns false if no tap could be created at all.
    func start() -> Bool {
        events = []
        pressedButtons = []
        lastTimestamp = CFAbsoluteTimeGetCurrent()

        let mouseTypes: [CGEventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                         .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged,
                                         .otherMouseDragged, .scrollWheel]
        let keyTypes: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]

        let callback: CGEventTapCallBack = { _, type, event, refcon in
            if let refcon {
                Unmanaged<RecorderEngine>.fromOpaque(refcon).takeUnretainedValue().handle(type: type, event: event)
            }
            return Unmanaged.passUnretained(event)
        }
        let me = Unmanaged.passUnretained(self).toOpaque()

        // HID-level tap sees everything, including system shortcuts like ⌘Tab / ⌘Space
        // that never reach a session-level tap.
        keyboardCaptured = true
        tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .listenOnly,
                                eventsOfInterest: mask(mouseTypes + keyTypes), callback: callback, userInfo: me)
        if tap == nil {
            tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                    eventsOfInterest: mask(mouseTypes + keyTypes), callback: callback, userInfo: me)
        }
        if tap == nil {
            keyboardCaptured = false
            tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                    eventsOfInterest: mask(mouseTypes), callback: callback, userInfo: me)
        }
        guard let tap else { return false }
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() -> [RecordedEvent] {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
            CFMachPortInvalidate(tap)
        }
        tap = nil
        runLoopSource = nil
        return events
    }

    private func mask(_ types: [CGEventType]) -> CGEventMask {
        types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
    }

    private func isOverOwnWindow(_ p: CGPoint) -> Bool {
        guard let primaryHeight = NSScreen.screens.first?.frame.height else { return false }
        for w in NSApp.windows where w.isVisible {
            let f = w.frame
            let cgRect = CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height)
            if cgRect.contains(p) { return true }
        }
        return false
    }

    private func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let loc = event.location
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        var button: Int64 = 0

        switch type {
        case .keyDown, .keyUp, .flagsChanged:
            if excludedKeyCodes.contains(keyCode) { return }
            if type == .flagsChanged && Modifier.forKeyCode(keyCode) == nil && keyCode != 57 { return }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            button = event.getIntegerValueField(.mouseEventButtonNumber)
            if isOverOwnWindow(loc) { return }
            pressedButtons.insert(button)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            button = event.getIntegerValueField(.mouseEventButtonNumber)
            guard pressedButtons.remove(button) != nil else { return }
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            button = event.getIntegerValueField(.mouseEventButtonNumber)
            guard pressedButtons.contains(button) else { return }
        case .scrollWheel:
            if isOverOwnWindow(loc) { return }
        default:
            return
        }

        let now = CFAbsoluteTimeGetCurrent()
        var e = RecordedEvent(type: type.rawValue, x: loc.x, y: loc.y, button: button,
                              flags: event.flags.rawValue,
                              clickState: event.getIntegerValueField(.mouseEventClickState),
                              delay: now - lastTimestamp, keyCode: keyCode)
        lastTimestamp = now

        if type == .scrollWheel {
            let continuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
            e.scrollIsContinuous = continuous
            if continuous {
                e.scrollDeltaY = Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))
                e.scrollDeltaX = Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
            } else {
                e.scrollDeltaY = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
                e.scrollDeltaX = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2))
            }
        }
        events.append(e)
        onCountChange?(events.count)
    }
}

// MARK: - Replayer

final class ReplayEngine: StoppableWorker {
    // State below is only touched on `queue`.
    private var src: CGEventSource?
    /// Modifier keys currently held down by the replay (key code -> modifier).
    private var heldModifiers: [Int64: Modifier] = [:]
    /// Modifiers we pressed ourselves for a key whose recording had no separate modifier press
    /// (recordings made before modifier capture existed). Released on that key's key-up.
    private var syntheticForKey: [Int64: [Int64]] = [:]
    private var pressedMouse: [Int64: CGPoint] = [:]

    private(set) var isPlaying = false

    init() { super.init(label: "com.noel.autoclicker.replay") }

    /// - Parameters:
    ///   - repeats: nil = until stopped
    func play(_ events: [RecordedEvent], repeats: Int?, waitBetween: Double, speed: Double,
              onPass: @escaping (Int) -> Void, onFinished: @escaping () -> Void) {
        guard !isPlaying else { return }
        isPlaying = true
        resetStop()
        queue.async { [self] in
            src = Input.source()
            var pass = 0
            outer: while !isStopped {
                if let repeats, pass >= repeats { break }
                if pass > 0 && !wait(waitBetween) { break }
                pass += 1
                let p = pass
                DispatchQueue.main.async { onPass(p) }
                for e in events {
                    if !wait(e.delay / max(speed, 0.01)) { break outer }
                    post(e)
                }
                releaseEverything()
            }
            releaseEverything()
            DispatchQueue.main.async {
                self.isPlaying = false
                onFinished()
            }
        }
    }

    // MARK: Posting

    private var currentModifierFlags: CGEventFlags {
        var f = CGEventFlags()
        for m in heldModifiers.values { f.insert(m.flag) }
        return f
    }

    private func postModifier(keyCode: Int64, down: Bool, flags: CGEventFlags) {
        guard let ev = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(keyCode), keyDown: down) else { return }
        ev.type = .flagsChanged
        ev.flags = flags
        ev.post(tap: .cghidEventTap)
    }

    private func post(_ e: RecordedEvent) {
        guard let type = e.cgType else { return }
        let point = CGPoint(x: e.x, y: e.y)
        let flags = CGEventFlags(rawValue: e.flags)

        switch type {
        case .flagsChanged:
            guard let mod = Modifier.forKeyCode(e.keyCode) else {
                // Caps Lock or other: pass through as-is.
                postModifier(keyCode: e.keyCode, down: true, flags: flags)
                return
            }
            let down = flags.contains(mod.flag)
            if down { heldModifiers[e.keyCode] = mod } else { heldModifiers[e.keyCode] = nil }
            postModifier(keyCode: e.keyCode, down: down, flags: flags)

        case .keyDown, .keyUp:
            let isDown = type == .keyDown
            if isDown {
                // Make sure every modifier the shortcut needs is physically held.
                var running = currentModifierFlags
                var added: [Int64] = syntheticForKey[e.keyCode] ?? []
                for mod in Modifier.modifiers(in: flags) where !running.contains(mod.flag) {
                    running.insert(mod.flag)
                    heldModifiers[mod.leftKeyCode] = mod
                    added.append(mod.leftKeyCode)
                    postModifier(keyCode: mod.leftKeyCode, down: true, flags: running)
                }
                if !added.isEmpty { syntheticForKey[e.keyCode] = added }
            }
            if let ev = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(e.keyCode), keyDown: isDown) {
                ev.flags = isDown ? flags.union(currentModifierFlags) : flags
                ev.post(tap: .cghidEventTap)
            }
            if !isDown, let added = syntheticForKey.removeValue(forKey: e.keyCode) {
                for code in added.reversed() {
                    heldModifiers[code] = nil
                    postModifier(keyCode: code, down: false, flags: currentModifierFlags)
                }
            }

        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            // Hover first so apps that react to the pointer see it arrive.
            CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
                .post(tap: .cghidEventTap)
            postMouse(type, e, point, flags)
            pressedMouse[e.button] = point

        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            postMouse(type, e, point, flags)
            pressedMouse[e.button] = nil

        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            postMouse(type, e, point, flags)
            pressedMouse[e.button] = point

        case .scrollWheel:
            let continuous = e.scrollIsContinuous ?? true
            let dy = Int32((e.scrollDeltaY ?? 0).rounded())
            let dx = Int32((e.scrollDeltaX ?? 0).rounded())
            if let ev = CGEvent(scrollWheelEvent2Source: src, units: continuous ? .pixel : .line,
                                wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) {
                ev.location = point
                ev.flags = flags
                ev.post(tap: .cghidEventTap)
            }

        default:
            break
        }
    }

    private func postMouse(_ type: CGEventType, _ e: RecordedEvent, _ point: CGPoint, _ flags: CGEventFlags) {
        let btn = CGMouseButton(rawValue: UInt32(clamping: e.button)) ?? .left
        guard let ev = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: point, mouseButton: btn) else { return }
        ev.setIntegerValueField(.mouseEventClickState, value: max(e.clickState, 1))
        ev.setIntegerValueField(.mouseEventButtonNumber, value: e.button)
        ev.flags = flags.union(currentModifierFlags)
        ev.post(tap: .cghidEventTap)
    }

    /// Lets go of anything still held so a stopped replay never leaves ⌘ or a mouse button stuck.
    private func releaseEverything() {
        for (button, point) in pressedMouse {
            let type: CGEventType = button == 0 ? .leftMouseUp : (button == 1 ? .rightMouseUp : .otherMouseUp)
            let btn = CGMouseButton(rawValue: UInt32(clamping: button)) ?? .left
            let ev = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: point, mouseButton: btn)
            ev?.setIntegerValueField(.mouseEventButtonNumber, value: button)
            ev?.post(tap: .cghidEventTap)
        }
        pressedMouse = [:]
        syntheticForKey = [:]
        for code in Array(heldModifiers.keys) {
            heldModifiers[code] = nil
            postModifier(keyCode: code, down: false, flags: currentModifierFlags)
        }
    }
}
