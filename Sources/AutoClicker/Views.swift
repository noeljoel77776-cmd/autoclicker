import SwiftUI

// MARK: - Building blocks

struct Card<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.leading, 10)
            VStack(alignment: .leading, spacing: 8) { content }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.12)))
        }
    }
}

struct NumberField: View {
    @Binding var value: Int
    var width: CGFloat = 70
    var range: ClosedRange<Int> = 0...1_000_000
    var step = 1
    var disabled = false
    var body: some View {
        HStack(spacing: 2) {
            TextField("", value: Binding(get: { value }, set: { value = min(max($0, range.lowerBound), range.upperBound) }),
                      format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.center)
                .frame(width: width)
            Stepper("", value: $value, in: range, step: step).labelsHidden()
        }
        .disabled(disabled)
    }
}

struct StatusRow: View {
    let active: Bool
    var color: Color = .green
    let text: String
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(active ? color : Color.secondary.opacity(0.6)).frame(width: 9, height: 9)
            Text(text).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            Spacer()
        }
    }
}

struct StartStopButtons: View {
    let running: Bool
    let startTitle: String
    let stopTitle: String
    let start: () -> Void
    let stop: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Button(action: start) {
                Label(startTitle, systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).disabled(running)
            Button(action: stop) {
                Label(stopTitle, systemImage: "stop.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered).controlSize(.large).disabled(!running)
        }
    }
}

struct ButtonTypePickers: View {
    @Binding var button: MouseButton
    @Binding var clickType: ClickType
    var body: some View {
        Grid(alignment: .leading, verticalSpacing: 8) {
            GridRow {
                Text("Mouse button:")
                Picker("", selection: $button) {
                    ForEach(MouseButton.displayOrder) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 200)
            }
            GridRow {
                Text("Click type:")
                Picker("", selection: $clickType) {
                    ForEach(ClickType.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 140)
            }
        }
    }
}

// MARK: - Root

struct ContentView: View {
    @ObservedObject var app = AppState.shared

    var body: some View {
        VStack(spacing: 12) {
            Picker("", selection: $app.tab) {
                Text("Auto Click").tag(0)
                Text("Sequence").tag(1)
                Text("Record & Replay").tag(2)
            }
            .pickerStyle(.segmented).labelsHidden()

            Group {
                switch app.tab {
                case 1: SequenceView(vm: app.sequence)
                case 2: RecorderView(vm: app.recorder)
                default: AutoClickView(vm: app.autoClick)
                }
            }

            Toggle("Keep this window on top of other apps", isOn: $app.alwaysOnTop)
                .font(.system(size: 12))
        }
        .padding(12)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Auto Click

struct AutoClickView: View {
    @ObservedObject var vm: AutoClickViewModel
    @ObservedObject var countdown: Countdown
    init(vm: AutoClickViewModel) { self.vm = vm; self.countdown = vm.countdown }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Card(title: "Click Interval") {
                HStack(spacing: 10) {
                    labeled("Hours") { NumberField(value: $vm.hours, width: 44, range: 0...999) }
                    labeled("Minutes") { NumberField(value: $vm.minutes, width: 44, range: 0...59) }
                    labeled("Seconds") { NumberField(value: $vm.seconds, width: 44, range: 0...59) }
                    labeled("Millis") { NumberField(value: $vm.millis, width: 52, range: 0...999, step: 10) }
                }.frame(maxWidth: .infinity)
            }
            Card(title: "Click Options") { ButtonTypePickers(button: $vm.button, clickType: $vm.clickType) }
            Card(title: "Click Repeat") {
                Picker("", selection: $vm.repeatUntilStopped) {
                    Text("Repeat until stopped").tag(true)
                    HStack { Text("Repeat"); NumberField(value: $vm.repeatCount, range: 1...10_000_000, disabled: vm.repeatUntilStopped); Text("times") }.tag(false)
                }.pickerStyle(.radioGroup).labelsHidden()
            }
            Card(title: "Cursor Position") {
                Picker("", selection: $vm.useCurrentLocation) {
                    Text("Current location").tag(true)
                    HStack {
                        Text("Pick location:")
                        Text(vm.pickedPoint.map { "(\(Int($0.x)), \(Int($0.y)))" } ?? "(not set)").foregroundStyle(.secondary)
                        Spacer()
                    }.tag(false)
                }.pickerStyle(.radioGroup).labelsHidden()
                    .overlay(alignment: .bottomTrailing) {
                        Button(countdown.remaining.map { "Move the mouse… \($0)" } ?? "Set (3s)") { vm.pickLocation() }
                            .disabled(countdown.remaining != nil)
                    }
            }
            StatusRow(active: vm.isRunning, text: vm.isRunning ? "Running · \(vm.clicksDone) clicks" : "Stopped")
            StartStopButtons(running: vm.isRunning, startTitle: "Start (F6)", stopTitle: "Stop (F6)", start: vm.start, stop: vm.stop)
            Text("Toggle from anywhere with F6 (use Fn+F6 if F6 controls keyboard brightness)")
                .font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
        .alert(item: $vm.alert) { Alert(title: Text($0.title), message: Text($0.message)) }
    }

    private func labeled<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 3) { Text(title).font(.system(size: 11)).foregroundStyle(.secondary); c() }
    }
}

// MARK: - Sequence

struct SequenceView: View {
    @ObservedObject var vm: SequenceViewModel
    @ObservedObject var countdown: Countdown
    init(vm: SequenceViewModel) { self.vm = vm; self.countdown = vm.countdown }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Card(title: "Click Points (in order)") {
                if vm.steps.isEmpty {
                    Text("No points yet. Click \u{201C}Add point\u{201D}, then hover the mouse where you want the click — it's captured after a 3-second countdown.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(Array(vm.steps.enumerated()), id: \.element.id) { i, step in
                                stepRow(i, step)
                            }
                        }
                    }.frame(maxHeight: 200)
                }
                HStack {
                    Button {
                        vm.addPoint()
                    } label: {
                        Label(countdown.remaining.map { "Move the mouse… \($0)" } ?? "Add point (3s)", systemImage: "plus.circle")
                    }.disabled(countdown.remaining != nil || vm.isRunning)
                    Spacer()
                    Button("Clear all") { vm.clearAll() }.disabled(vm.steps.isEmpty || vm.isRunning)
                }
            }
            Card(title: "Click Options") { ButtonTypePickers(button: $vm.button, clickType: $vm.clickType) }
            Card(title: "Loop") {
                Picker("", selection: $vm.loopUntilStopped) {
                    Text("Loop until stopped").tag(true)
                    HStack { Text("Loop"); NumberField(value: $vm.loopCount, range: 1...1_000_000, disabled: vm.loopUntilStopped); Text("times") }.tag(false)
                }.pickerStyle(.radioGroup).labelsHidden()
            }
            StatusRow(active: vm.isRunning,
                      text: vm.isRunning ? "Running · step \((vm.currentStep ?? 0) + 1) of \(vm.steps.count) · loop \(vm.loopsDone + 1)" : "Stopped")
            StartStopButtons(running: vm.isRunning, startTitle: "Start (F9)", stopTitle: "Stop (F9)", start: vm.start, stop: vm.stop)
            Text("Clicks each point in order, waits each point's own delay, then loops. Toggle from anywhere with F9.")
                .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity)
        }
        .alert(item: $vm.alert) { Alert(title: Text($0.title), message: Text($0.message)) }
    }

    private func stepRow(_ i: Int, _ step: SequenceStep) -> some View {
        let binding = Binding<SequenceStep>(
            get: { vm.steps.first { $0.id == step.id } ?? step },
            set: { new in if let idx = vm.steps.firstIndex(where: { $0.id == step.id }) { vm.steps[idx] = new } })
        return HStack(spacing: 6) {
            Text("\(i + 1)").font(.system(size: 11, weight: .bold)).frame(width: 18)
                .foregroundStyle(vm.currentStep == i ? Color.accentColor : .secondary)
            Text("(\(Int(step.x)), \(Int(step.y)))").font(.system(size: 11)).monospacedDigit().frame(width: 84, alignment: .leading)
            Text("Wait after click").font(.system(size: 11)).foregroundStyle(.secondary)
            TextField("", value: binding.waitSeconds, format: .number.grouping(.never)).frame(width: 36).textFieldStyle(.roundedBorder)
            Text("s").font(.system(size: 11))
            TextField("", value: binding.waitMilliseconds, format: .number.grouping(.never)).frame(width: 44).textFieldStyle(.roundedBorder)
            Text("ms").font(.system(size: 11))
            Spacer(minLength: 0)
            Button { vm.remove(step) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).disabled(vm.isRunning)
        }
    }
}

// MARK: - Record & Replay

struct RecorderView: View {
    @ObservedObject var vm: RecorderViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Card(title: "Recording") {
                HStack {
                    Button { vm.toggleRecording() } label: {
                        Label(vm.isRecording ? "Stop recording (F7)" : "Record (F7)",
                              systemImage: vm.isRecording ? "stop.circle.fill" : "record.circle")
                    }
                    .tint(vm.isRecording ? .red : nil)
                    .disabled(vm.isPlaying)
                    Spacer()
                    Button("Clear") { vm.clear() }.disabled(vm.events.isEmpty && !vm.isRecording)
                }
                Text("Records your clicks, drags, scrolling, keystrokes and keyboard shortcuts (⌘C, ⌘V, ⌘Tab, ⇧⌘4 …) everywhere on screen. Clicks on this window are ignored — use F7 to start/stop so those keypresses aren't recorded either.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if vm.isRecording && !vm.keyboardCaptured {
                    Text("Keyboard capture unavailable — recording mouse only. Grant Input Monitoring to include keystrokes.")
                        .font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
            Card(title: "Playback") {
                Picker("", selection: $vm.replayUntilStopped) {
                    Text("Replay until stopped").tag(true)
                    HStack { Text("Replay"); NumberField(value: $vm.replayCount, range: 1...1_000_000, disabled: vm.replayUntilStopped); Text("times") }.tag(false)
                }.pickerStyle(.radioGroup).labelsHidden()
                HStack {
                    Text("Wait between replays:")
                    TextField("", value: $vm.waitSeconds, format: .number.grouping(.never)).frame(width: 50).textFieldStyle(.roundedBorder).multilineTextAlignment(.center)
                    Text("s").foregroundStyle(.secondary)
                    TextField("", value: $vm.waitMilliseconds, format: .number.grouping(.never)).frame(width: 50).textFieldStyle(.roundedBorder).multilineTextAlignment(.center)
                    Text("ms").foregroundStyle(.secondary)
                }
                HStack {
                    Text("Speed:")
                    Picker("", selection: $vm.speed) {
                        ForEach(RecorderViewModel.speedOptions, id: \.self) { s in
                            Text(s == 0.5 ? "0.5×" : "\(Int(s))×").tag(s)
                        }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 210)
                }
            }
            StatusRow(active: vm.isRecording || vm.isPlaying, color: vm.isRecording ? .red : .green, text: statusText)
            StartStopButtons(running: vm.isPlaying, startTitle: "Play (F8)", stopTitle: "Stop (F8)",
                             start: vm.play, stop: vm.stopPlayback)
            Text("F7 records · F8 replays — both work from anywhere")
                .font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
        .alert(item: $vm.alert) { Alert(title: Text($0.title), message: Text($0.message)) }
    }

    private var statusText: String {
        if vm.isRecording { return "Recording… \(vm.liveCount) events" }
        if vm.events.isEmpty { return "No recording yet" }
        let summary = "\(vm.events.count) events · \(String(format: "%.1fs", vm.duration))"
        if vm.isPlaying { return "Playing · pass \(vm.passes) · \(summary)" }
        return summary
    }
}
