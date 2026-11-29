import AppKit
import Combine
import SwiftUI

/// Pomodoro: focus sessions with short breaks, four sessions to a round.
final class TimerFeature: Feature {
    enum Phase { case focus, rest }

    @Published private(set) var phase: Phase = .focus
    @Published private(set) var remaining: Int
    @Published private(set) var running = false
    @Published private(set) var session = 1

    private let settings: AppSettings
    private var ticker: Timer?
    /// True once the current phase has been started; until then it follows the length in Settings.
    private var started = false
    private var bag = Set<AnyCancellable>()

    init(settings: AppSettings) {
        self.settings = settings
        remaining = settings.focusMinutes * 60
        super.init(id: "timer", name: "Timer", symbol: "timer",
                   tint: Color(red: 0.76, green: 0.25, blue: 0.05),
                   summary: "Focus sessions with short breaks in between")
        // A new focus or break length applies straight away to a phase that hasn't started yet
        // (otherwise the idle timer would look part-done and show in the closed notch).
        settings.$focusMinutes.combineLatest(settings.$breakMinutes).dropFirst()
            .sink { [weak self] focus, rest in
                guard let self, !self.started else { return }
                self.remaining = (self.phase == .focus ? focus : rest) * 60
            }
            .store(in: &bag)
    }

    var total: Int { (phase == .focus ? settings.focusMinutes : settings.breakMinutes) * 60 }
    var progress: Double { 1 - Double(remaining) / Double(max(total, 1)) }
    var timeText: String { String(format: "%d:%02d", remaining / 60, remaining % 60) }
    var phaseText: String { phase == .focus ? "Focus · session \(session) of 4" : "Break" }

    override var isLive: Bool { running || remaining < total }
    override var closedBehaviour: String { "Shows while running" }

    override func content() -> AnyView { AnyView(TimerOpenView(timer: self)) }
    override func compact() -> AnyView { AnyView(TimerCompactView(timer: self)) }
    override func splitWing() -> (left: AnyView, right: AnyView) {
        (AnyView(TimerRing(timer: self, size: 18, line: 3)), AnyView(TimerTime(timer: self, size: 13)))
    }
    override func settingsView() -> AnyView? { AnyView(TimerSettingsView(timer: self, settings: settings)) }

    func toggle() { running ? pause() : resume() }

    func resume() {
        running = true
        started = true
        ticker?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    func pause() {
        running = false
        ticker?.invalidate()
        ticker = nil
    }

    func reset() {
        pause()
        phase = .focus
        session = 1
        started = false
        remaining = total
    }

    func skip() { finishPhase(notify: false) }

    private func tick() {
        remaining -= 1
        if remaining <= 0 { finishPhase(notify: true) }
    }

    private func finishPhase(notify: Bool) {
        pause()
        let endedFocus = phase == .focus
        if endedFocus {
            phase = .rest
        } else {
            phase = .focus
            session = session % 4 + 1
        }
        started = false
        remaining = total
        guard notify else { return }
        NSSound(named: "Glass")?.play()
        host?.post(NotchEvent(
            left: AnyView(HStack(spacing: 8) {
                Image(systemName: endedFocus ? "cup.and.saucer.fill" : "brain.head.profile")
                Text(endedFocus ? "Focus done" : "Break over").font(.system(size: 13, weight: .semibold))
            }),
            right: AnyView(Text(endedFocus ? "\(settings.breakMinutes) min break" : "Next: session \(session)")
                .font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))),
            duration: 5
        ))
    }
}

private struct TimerRing: View {
    @ObservedObject var timer: TimerFeature
    let size: CGFloat
    let line: CGFloat
    var body: some View {
        ProgressRing(progress: timer.progress, lineWidth: line,
                     tint: timer.phase == .focus ? .notchAccent : Color(red: 0.2, green: 0.7, blue: 0.4))
            .frame(width: size, height: size)
            .accessibilityLabel("\(Int(timer.progress * 100)) percent done")
    }
}

private struct TimerTime: View {
    @ObservedObject var timer: TimerFeature
    let size: CGFloat
    var body: some View {
        Text(timer.timeText)
            .font(.system(size: size, weight: .semibold).monospacedDigit())
            .opacity(timer.running ? 1 : 0.6)
    }
}

private struct TimerCompactView: View {
    @ObservedObject var timer: TimerFeature
    var body: some View {
        HStack(spacing: 6) {
            TimerRing(timer: timer, size: 15, line: 2.5)
            TimerTime(timer: timer, size: 12)
        }
    }
}

private struct TimerOpenView: View {
    @ObservedObject var timer: TimerFeature

    var body: some View {
        HStack(spacing: 22) {
            TimerRing(timer: timer, size: 92, line: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(timer.phaseText).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.6))
                Text(timer.timeText)
                    .font(.system(size: 44, weight: .semibold).monospacedDigit())
            }
            Spacer()
            HStack(spacing: 8) {
                Button(timer.running ? "Pause" : "Start") { timer.toggle() }
                    .buttonStyle(PillButtonStyle(primary: true))
                Button("Skip") { timer.skip() }
                    .buttonStyle(PillButtonStyle())
                RoundButton(symbol: "arrow.counterclockwise", label: "Reset") { timer.reset() }
            }
        }
    }
}

private struct TimerSettingsView: View {
    let timer: TimerFeature
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Stepper("Focus: \(settings.focusMinutes) min", value: $settings.focusMinutes, in: 5...90, step: 5)
                Stepper("Break: \(settings.breakMinutes) min", value: $settings.breakMinutes, in: 1...30)
                Text("A timer that hasn't started picks up the new length now; a running one at the next reset.").font(.callout).foregroundStyle(.secondary)
                Button("Reset timer now") { timer.reset() }
            }
        }
        .formStyle(.grouped)
    }
}
