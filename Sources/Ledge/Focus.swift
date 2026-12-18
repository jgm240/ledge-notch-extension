import Combine
import SwiftUI

/// A Pomodoro cycle: focus, then a break, until stopped. Music pauses for breaks, and two Shortcuts
/// ("Ledge Focus On" and "Ledge Focus Off"), if you make them, switch Do Not Disturb.
final class FocusService: ObservableObject {
    enum Phase { case off, focus, rest }

    @Published private(set) var phase = Phase.off
    @Published private(set) var end = Date()
    @Published private(set) var rounds = 0
    private(set) var length: TimeInterval = 1
    var onPhase: (Phase) -> Void = { _ in }
    private var timer: Timer?

    static let onShortcut = "Ledge Focus On", offShortcut = "Ledge Focus Off"

    var fractionLeft: Double { phase == .off ? 0 : min(max(end.timeIntervalSinceNow / length, 0), 1) }

    func start() {
        rounds = 0
        enter(.focus)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    }

    func stop() {
        timer?.invalidate()
        enter(.off)
    }

    func skip() { enter(phase == .focus ? .rest : .focus) }

    private func tick() {
        if Date() >= end {
            if phase == .focus { rounds += 1 }
            skip()
        } else {
            objectWillChange.send()         // moves the ring along
        }
    }

    private func enter(_ new: Phase) {
        let minutes = UserDefaults.standard.integer(forKey: new == .rest ? SettingsKey.breakMinutes : SettingsKey.focusMinutes)
        length = TimeInterval(max(minutes, 1) * 60)
        end = Date().addingTimeInterval(length)
        phase = new
        Self.run(new == .focus ? Self.onShortcut : Self.offShortcut)
        onPhase(new)
    }

    /// Does nothing when the Shortcut doesn't exist.
    private static func run(_ name: String) {
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["run", name]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
        }
    }
}

struct FocusView: View {
    @ObservedObject var focus: FocusService
    @AppStorage(SettingsKey.focusMinutes) private var focusMinutes = 25
    @AppStorage(SettingsKey.breakMinutes) private var breakMinutes = 5

    var body: some View {
        HStack(spacing: 24) {
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 8)
                Circle().trim(from: 0, to: focus.phase == .off ? 1 : focus.fractionLeft)
                    .stroke(tint, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if focus.phase == .off {
                    Text("\(focusMinutes):00").font(Theme.font(22, .bold).monospacedDigit())
                } else {
                    Text(focus.end, style: .timer).font(Theme.font(22, .bold).monospacedDigit())
                        .multilineTextAlignment(.center)
                }
            }
            .frame(width: 112, height: 112)

            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(Theme.font(17, .bold))
                Text(focus.phase == .off
                     ? "\(focusMinutes) minutes of work, \(breakMinutes) of rest. Music pauses for breaks."
                     : "Rounds done: \(focus.rounds)")
                    .font(Theme.font(11)).foregroundStyle(Theme.secondary)
                HStack(spacing: 8) {
                    if focus.phase == .off {
                        Button("Start", action: focus.start).buttonStyle(ChipButtonStyle(tint: Theme.pink))
                        Stepper("Work \(focusMinutes)", value: $focusMinutes, in: 5...90, step: 5)
                        Stepper("Rest \(breakMinutes)", value: $breakMinutes, in: 1...30)
                    } else {
                        Button("Skip", action: focus.skip).buttonStyle(ChipButtonStyle(tint: Theme.cyan))
                        Button("Stop", action: focus.stop).buttonStyle(ChipButtonStyle(tint: Theme.pink))
                    }
                }
                .font(Theme.font(11, .medium))
            }
            Spacer(minLength: 0)
        }
    }

    private var tint: Color { focus.phase == .rest ? Theme.cyan : Theme.pink }
    private var title: String {
        switch focus.phase {
        case .off: "Focus"
        case .focus: "Stay on it"
        case .rest: "Take a break"
        }
    }
}
