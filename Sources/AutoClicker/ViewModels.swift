import AppKit
import Combine
import SwiftUI

struct AlertInfo: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

private let defaults = UserDefaults.standard

/// Shows the "needs Accessibility" alert if the permission is missing. Returns true if granted.
private func requireAccessibility(_ reason: String, alert: inout AlertInfo?) -> Bool {
    if Input.hasAccessibility(prompt: false) { return true }
    _ = Input.hasAccessibility(prompt: true)
    alert = AlertInfo(title: reason,
                      message: "Enable it in System Settings > Privacy & Security > Accessibility, then try again.")
    return false
}

// MARK: - Countdown (shared by "Set (3s)" and "Add point (3s)")

final class Countdown: ObservableObject {
    @Published var remaining: Int? = nil
    private var timer: Timer?

    func start(seconds: Int = 3, completion: @escaping (CGPoint) -> Void) {
        timer?.invalidate()
        remaining = seconds
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            guard let self, let r = self.remaining else { t.invalidate(); return }
            if r <= 1 {
                t.invalidate()
                self.remaining = nil
                completion(Input.cursorLocation)
            } else {
                self.remaining = r - 1
            }
        }
    }
}

// MARK: - Auto Click

final class AutoClickViewModel: ObservableObject {
    @Published var hours = defaults.integer(forKey: "ac.hours") { didSet { defaults.set(hours, forKey: "ac.hours") } }
    @Published var minutes = defaults.integer(forKey: "ac.minutes") { didSet { defaults.set(minutes, forKey: "ac.minutes") } }
    @Published var seconds = defaults.integer(forKey: "ac.seconds") { didSet { defaults.set(seconds, forKey: "ac.seconds") } }
    @Published var millis = (defaults.object(forKey: "ac.millis") as? Int) ?? 100 { didSet { defaults.set(millis, forKey: "ac.millis") } }
    @Published var button = MouseButton(rawValue: defaults.integer(forKey: "ac.button")) ?? .left { didSet { defaults.set(button.rawValue, forKey: "ac.button") } }
    @Published var clickType = ClickType(rawValue: defaults.integer(forKey: "ac.clickType")) ?? .single { didSet { defaults.set(clickType.rawValue, forKey: "ac.clickType") } }
    @Published var repeatUntilStopped = (defaults.object(forKey: "ac.untilStopped") as? Bool) ?? true { didSet { defaults.set(repeatUntilStopped, forKey: "ac.untilStopped") } }
    @Published var repeatCount = (defaults.object(forKey: "ac.repeatCount") as? Int) ?? 100 { didSet { defaults.set(repeatCount, forKey: "ac.repeatCount") } }
    @Published var useCurrentLocation = (defaults.object(forKey: "ac.current") as? Bool) ?? true { didSet { defaults.set(useCurrentLocation, forKey: "ac.current") } }
    @Published var pickedPoint: CGPoint? = nil

    @Published var isRunning = false { didSet { KeepAwake.shared.set("autoClick", active: isRunning) } }
    @Published var clicksDone = 0
    @Published var alert: AlertInfo?
    let countdown = Countdown()
    private let worker = StoppableWorker(label: "com.noel.autoclicker.click")

    var interval: Double { Double(hours) * 3600 + Double(minutes) * 60 + Double(seconds) + Double(millis) / 1000 }

    func pickLocation() { countdown.start { [weak self] p in self?.pickedPoint = p; self?.useCurrentLocation = false } }

    func toggle() { isRunning ? stop() : start() }

    func start() {
        guard !isRunning else { return }
        guard interval > 0 else { alert = AlertInfo(title: "Set a click interval greater than 0.", message: ""); return }
        if !useCurrentLocation && pickedPoint == nil {
            alert = AlertInfo(title: "Pick a location first, or switch to Current location.", message: ""); return
        }
        guard requireAccessibility("Auto Clicker needs the Accessibility permission to click.", alert: &alert) else { return }

        let interval = interval, button = button, type = clickType
        let limit: Int? = repeatUntilStopped ? nil : max(repeatCount, 1)
        let fixed: CGPoint? = useCurrentLocation ? nil : pickedPoint
        isRunning = true
        clicksDone = 0
        worker.resetStop()
        worker.queue.async { [weak self] in
            guard let self else { return }
            var n = 0
            while !self.worker.isStopped {
                if let limit, n >= limit { break }
                Input.click(at: fixed ?? Input.cursorLocation, button: button, type: type)
                n += 1
                let done = n
                DispatchQueue.main.async { self.clicksDone = done }
                if let limit, n >= limit { break }
                if !self.worker.wait(interval) { break }
            }
            DispatchQueue.main.async { self.isRunning = false }
        }
    }

    func stop() { worker.stop() }
}

// MARK: - Sequence

struct SequenceStep: Codable, Identifiable, Equatable {
    var id = UUID()
    var x: Double
    var y: Double
    var waitSeconds: Int = 1
    var waitMilliseconds: Int = 0
    var wait: Double { Double(waitSeconds) + Double(waitMilliseconds) / 1000 }
}

final class SequenceViewModel: ObservableObject {
    @Published var steps: [SequenceStep] = {
        guard let d = defaults.data(forKey: "clickSequenceSteps"),
              let s = try? JSONDecoder().decode([SequenceStep].self, from: d) else { return [] }
        return s
    }() { didSet { if let d = try? JSONEncoder().encode(steps) { defaults.set(d, forKey: "clickSequenceSteps") } } }
    @Published var button = MouseButton(rawValue: defaults.integer(forKey: "seq.button")) ?? .left { didSet { defaults.set(button.rawValue, forKey: "seq.button") } }
    @Published var clickType = ClickType(rawValue: defaults.integer(forKey: "seq.clickType")) ?? .single { didSet { defaults.set(clickType.rawValue, forKey: "seq.clickType") } }
    @Published var loopUntilStopped = (defaults.object(forKey: "seq.untilStopped") as? Bool) ?? true { didSet { defaults.set(loopUntilStopped, forKey: "seq.untilStopped") } }
    @Published var loopCount = (defaults.object(forKey: "seq.loopCount") as? Int) ?? 10 { didSet { defaults.set(loopCount, forKey: "seq.loopCount") } }

    @Published var isRunning = false { didSet { KeepAwake.shared.set("sequence", active: isRunning) } }
    @Published var currentStep: Int? = nil
    @Published var loopsDone = 0
    @Published var alert: AlertInfo?
    let countdown = Countdown()
    private let worker = StoppableWorker(label: "com.noel.autoclicker.sequence")

    func addPoint() { countdown.start { [weak self] p in self?.steps.append(SequenceStep(x: p.x, y: p.y)) } }
    func remove(_ step: SequenceStep) { steps.removeAll { $0.id == step.id } }
    func clearAll() { steps = [] }

    func toggle() { isRunning ? stop() : start() }

    func start() {
        guard !isRunning else { return }
        guard !steps.isEmpty else { alert = AlertInfo(title: "Add at least one point first.", message: ""); return }
        guard requireAccessibility("Auto Clicker needs the Accessibility permission to click.", alert: &alert) else { return }
        let steps = steps, button = button, type = clickType
        let limit: Int? = loopUntilStopped ? nil : max(loopCount, 1)
        isRunning = true
        loopsDone = 0
        worker.resetStop()
        worker.queue.async { [weak self] in
            guard let self else { return }
            var loops = 0
            outer: while !self.worker.isStopped {
                if let limit, loops >= limit { break }
                for (i, s) in steps.enumerated() {
                    if self.worker.isStopped { break outer }
                    DispatchQueue.main.async { self.currentStep = i }
                    Input.click(at: CGPoint(x: s.x, y: s.y), button: button, type: type)
                    if !self.worker.wait(s.wait) { break outer }
                }
                loops += 1
                let l = loops
                DispatchQueue.main.async { self.loopsDone = l }
            }
            DispatchQueue.main.async { self.isRunning = false; self.currentStep = nil }
        }
    }

    func stop() { worker.stop() }
}

// MARK: - Record & Replay

final class RecorderViewModel: ObservableObject {
    @Published var events: [RecordedEvent] = {
        guard let d = defaults.data(forKey: "recordedMacro"),
              let e = try? JSONDecoder().decode([RecordedEvent].self, from: d) else { return [] }
        return e
    }() { didSet { if let d = try? JSONEncoder().encode(events) { defaults.set(d, forKey: "recordedMacro") } } }

    @Published var replayUntilStopped = (defaults.object(forKey: "rec.untilStopped") as? Bool) ?? true { didSet { defaults.set(replayUntilStopped, forKey: "rec.untilStopped") } }
    @Published var replayCount = (defaults.object(forKey: "rec.count") as? Int) ?? 10 { didSet { defaults.set(replayCount, forKey: "rec.count") } }
    @Published var waitSeconds = defaults.integer(forKey: "rec.waitSeconds") { didSet { defaults.set(waitSeconds, forKey: "rec.waitSeconds") } }
    @Published var waitMilliseconds = defaults.integer(forKey: "rec.waitMs") { didSet { defaults.set(waitMilliseconds, forKey: "rec.waitMs") } }
    @Published var speed = (defaults.object(forKey: "rec.speed") as? Double) ?? 1 { didSet { defaults.set(speed, forKey: "rec.speed") } }
    static let speedOptions: [Double] = [0.5, 1, 2, 4]

    @Published var isRecording = false
    @Published var isPlaying = false { didSet { KeepAwake.shared.set("replay", active: isPlaying) } }
    @Published var liveCount = 0
    @Published var passes = 0
    @Published var keyboardCaptured = true
    @Published var alert: AlertInfo?

    private let recorder = RecorderEngine()
    private let replayer = ReplayEngine()

    var duration: Double { events.reduce(0) { $0 + $1.delay } }

    init() {
        recorder.onCountChange = { [weak self] n in self?.liveCount = n }
    }

    func toggleRecording() { isRecording ? stopRecording() : startRecording() }

    func startRecording() {
        guard !isRecording else { return }
        if isPlaying { replayer.stop() }
        _ = Input.hasInputMonitoring(prompt: true)
        guard recorder.start() else {
            alert = AlertInfo(title: "Auto Clicker needs the Input Monitoring permission to record your actions.",
                              message: "Enable it in System Settings > Privacy & Security > Input Monitoring, then try again. You may need to quit and reopen the app.")
            return
        }
        keyboardCaptured = recorder.keyboardCaptured
        liveCount = 0
        isRecording = true
    }

    func stopRecording() {
        guard isRecording else { return }
        events = recorder.stop()
        isRecording = false
    }

    func clear() {
        if isRecording { _ = recorder.stop(); isRecording = false }
        events = []
    }

    func togglePlayback() { isPlaying ? stopPlayback() : play() }

    func play() {
        guard !isPlaying else { return }
        if isRecording { stopRecording() }
        guard !events.isEmpty else {
            alert = AlertInfo(title: "Nothing to play — record some actions first (F7).", message: ""); return
        }
        guard requireAccessibility("Auto Clicker needs the Accessibility permission to replay actions.", alert: &alert) else { return }
        isPlaying = true
        passes = 0
        replayer.play(events,
                      repeats: replayUntilStopped ? nil : max(replayCount, 1),
                      waitBetween: Double(waitSeconds) + Double(waitMilliseconds) / 1000,
                      speed: speed,
                      onPass: { [weak self] n in self?.passes = n },
                      onFinished: { [weak self] in self?.isPlaying = false })
    }

    func stopPlayback() { replayer.stop() }

    func stopAll() {
        if isRecording { stopRecording() }
        replayer.stop()
    }
}

// MARK: - App state

final class AppState: ObservableObject {
    static let shared = AppState()

    let autoClick = AutoClickViewModel()
    let sequence = SequenceViewModel()
    let recorder = RecorderViewModel()

    @Published var alwaysOnTop = (defaults.object(forKey: "alwaysOnTop") as? Bool) ?? true {
        didSet { defaults.set(alwaysOnTop, forKey: "alwaysOnTop"); applyAlwaysOnTop() }
    }
    @Published var tab = defaults.integer(forKey: "startTab") { didSet { defaults.set(tab, forKey: "startTab") } }

    private init() {
        HotKeyCenter.shared.register(.f6) { [weak self] in self?.autoClick.toggle() }
        HotKeyCenter.shared.register(.f7) { [weak self] in self?.recorder.toggleRecording() }
        HotKeyCenter.shared.register(.f8) { [weak self] in self?.recorder.togglePlayback() }
        HotKeyCenter.shared.register(.f9) { [weak self] in self?.sequence.toggle() }
    }

    func applyAlwaysOnTop() {
        for w in NSApp.windows { w.level = alwaysOnTop ? .floating : .normal }
    }

    func stopAll() {
        autoClick.stop()
        sequence.stop()
        recorder.stopAll()
    }
}
