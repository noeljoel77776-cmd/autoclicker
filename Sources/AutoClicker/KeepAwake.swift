import Foundation
import IOKit.pwr_mgt

/// Keeps the Mac (and this app) fully awake while any clicking / replay job runs.
///
/// Without this, synthetic clicks do not count as user activity, so macOS:
///  - lets the system idle-sleep (this Mac is set to sleep after 1 minute),
///  - dims/sleeps the display and starts the screen saver / lock,
///  - App-Naps the app, throttling its background timing loop.
/// The job then "pauses" until the user touches the laptop.
final class KeepAwake {
    static let shared = KeepAwake()

    private let lock = NSLock()
    private var holders = Set<String>()
    private var activity: NSObjectProtocol?
    private var displayAssertion: IOPMAssertionID = 0
    private var heartbeat: DispatchSourceTimer?

    /// Mark a job (e.g. "autoClick") active or inactive. Safe from any thread.
    func set(_ key: String, active: Bool) {
        lock.lock(); defer { lock.unlock() }
        let wasEmpty = holders.isEmpty
        if active { holders.insert(key) } else { holders.remove(key) }
        if wasEmpty && !holders.isEmpty { begin() }
        if !wasEmpty && holders.isEmpty { end() }
    }

    private func begin() {
        // Disables App Nap + idle system sleep + idle display sleep, high timer precision.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled, .idleDisplaySleepDisabled, .latencyCritical],
            reason: "Auto Clicker is running")
        IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString,
                                    IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                    "Auto Clicker is running" as CFString,
                                    &displayAssertion)
        // Periodically tell macOS the user is active so the screen saver / auto-lock never kicks in.
        let t = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        t.schedule(deadline: .now(), repeating: 30)
        t.setEventHandler {
            var id: IOPMAssertionID = 0
            IOPMAssertionDeclareUserActivity("Auto Clicker is running" as CFString, kIOPMUserActiveLocal, &id)
        }
        t.resume()
        heartbeat = t
    }

    private func end() {
        heartbeat?.cancel(); heartbeat = nil
        if displayAssertion != 0 { IOPMAssertionRelease(displayAssertion); displayAssertion = 0 }
        if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
    }
}
