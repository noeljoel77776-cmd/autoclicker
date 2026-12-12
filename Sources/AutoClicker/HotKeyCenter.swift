import Carbon
import Foundation

/// Global hotkeys via Carbon RegisterEventHotKey (no permission needed).
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    enum Key: UInt32 {
        case f6 = 97, f7 = 98, f8 = 100, f9 = 101
    }

    private var handlers: [UInt32: () -> Void] = [:]
    private var hotKeyRefs: [EventHotKeyRef?] = []
    private var handlerRef: EventHandlerRef?
    private var nextID: UInt32 = 1

    func register(_ key: Key, handler: @escaping () -> Void) {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        handlers[id] = handler
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x41434C4B) /* 'ACLK' */, id: id)
        let status = RegisterEventHotKey(key.rawValue, 0, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        if status != noErr { NSLog("AutoClicker: failed to register hotkey \(key) (\(status))") }
        hotKeyRefs.append(ref)
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { HotKeyCenter.shared.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, &handlerRef)
    }
}
