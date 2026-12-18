import Combine
import SwiftUI

/// The Garmin watch, through the Instinct Companion app: its status files for reading, its URL scheme for actions.
final class WatchService: ObservableObject {
    struct Status: Decodable {
        var updated: String?
        var connected: Bool?
        var batteryPercent: Int?
        var heartRate: Int?
        var restingHeartRate: Int?
        var steps: Int?
        var stepGoal: Int?
    }
    struct Widget: Decodable {
        var heartRateTrend: [Int]?
        var sleepMinutes: Int?
        var readinessScore: Int?
        var readinessLabel: String?
        var weatherTitle: String?
        var weatherSymbol: String?
        var temperatureC: Int?
    }

    @Published private(set) var status: Status?
    @Published private(set) var trend: [Int] = []
    @Published private(set) var widget: Widget?
    var onAlert: (_ symbol: String, _ title: String, _ detail: String) -> Void = { _, _, _ in }

    private var timer: Timer?
    private var warnedBattery = false
    private var lastHeartAlert = Date.distantPast
    private var highReadings = 0
    private var stepHistory: [(at: Date, steps: Int)] = []
    private var lastReading: String?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 5
    }

    /// Low battery, the step goal, and a fast pulse while not walking. A convenience, not a medical monitor.
    private func checkAlerts() {
        guard UserDefaults.standard.bool(forKey: SettingsKey.watchAlerts), let status, status.connected == true,
              status.updated != lastReading else { return }
        lastReading = status.updated

        if let battery = status.batteryPercent {
            if battery <= 20 && !warnedBattery {
                warnedBattery = true
                onAlert("battery.25percent", "Watch battery low", "\(battery)%")
            } else if battery > 30 {
                warnedBattery = false
            }
        }
        if let steps = status.steps, let goal = status.stepGoal, goal > 0, steps >= goal {
            let today = Calendar.current.startOfDay(for: .now).timeIntervalSince1970
            if UserDefaults.standard.double(forKey: "stepGoalDay") != today {
                UserDefaults.standard.set(today, forKey: "stepGoalDay")
                onAlert("figure.walk", "Step goal reached", steps.formatted())
            }
        }
        if let steps = status.steps {
            stepHistory.append((.now, steps))
            stepHistory.removeAll { Date().timeIntervalSince($0.at) > 300 }
        }
        let still = stepHistory.count > 1 && stepHistory.last!.steps - stepHistory.first!.steps < 40
        let limit = UserDefaults.standard.integer(forKey: SettingsKey.heartLimit)
        highReadings = still && (status.heartRate ?? 0) >= limit ? highReadings + 1 : 0
        if highReadings >= 3 && Date().timeIntervalSince(lastHeartAlert) > 1800 {
            lastHeartAlert = .now
            onAlert("heart.fill", "High heart rate", "\(status.heartRate ?? 0) bpm")
        }
    }

    private let folder = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/InstinctCompanion")

    func refresh() {
        func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
            (try? Data(contentsOf: folder.appendingPathComponent(name))).flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
        let new = load(Status.self, "status.json")
        // Older than ten minutes means the companion app has stopped writing.
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = new?.updated.flatMap { formatter.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
        status = stamp.map { Date().timeIntervalSince($0) < 600 } ?? true ? new : nil
        widget = load(Widget.self, "widget.json")
        trend = widget?.heartRateTrend ?? []
        checkAlerts()
    }

    func perform(_ action: String) {
        guard let url = URL(string: "instinct://" + action) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.open(url, configuration: configuration)
    }
}

private struct Sparkline: Shape {
    let values: [Int]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard values.count > 1, let low = values.min(), let high = values.max() else { return path }
        for (i, value) in values.enumerated() {
            let point = CGPoint(x: rect.minX + rect.width * CGFloat(i) / CGFloat(values.count - 1),
                                y: rect.maxY - rect.height * CGFloat(value - low) / CGFloat(max(high - low, 1)))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

struct WatchView: View {
    @ObservedObject var watch: WatchService
    @Environment(\.cornerScale) private var cornerScale
    @State private var ringing = false
    private let timer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if let status = watch.status, status.connected == true { dashboard(status) } else { offline }
        }
        .onAppear { watch.refresh() }
        .onReceive(timer) { _ in watch.refresh() }
    }

    private var offline: some View {
        VStack(spacing: 8) {
            Image(systemName: "applewatch.slash").font(.system(size: 24)).foregroundStyle(Theme.secondary)
            Text("Watch not connected").font(Theme.font(13, .semibold))
            Button("Open Instinct Companion") { watch.perform("open") }.buttonStyle(ChipButtonStyle(tint: Theme.cyan))
        }
    }

    private func dashboard(_ status: WatchService.Status) -> some View {
        HStack(spacing: 10) {
            card("Heart rate", "heart.fill", Theme.pink) {
                value(status.heartRate.map(String.init) ?? "–", "bpm")
                Sparkline(values: watch.trend)
                    .stroke(Theme.pink, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .frame(height: 24)
            }
            card("Steps", "figure.walk", Theme.cyan) {
                value(status.steps.map { $0.formatted() } ?? "–", "")
                ProgressView(value: min(Double(status.steps ?? 0) / Double(max(status.stepGoal ?? 1, 1)), 1))
                    .tint(Theme.cyan)
                Text("of \((status.stepGoal ?? 0).formatted())").font(Theme.font(10)).foregroundStyle(Theme.secondary)
            }
            card("Battery", "battery.100percent", .green) {
                value(status.batteryPercent.map(String.init) ?? "–", "%")
                ProgressView(value: Double(status.batteryPercent ?? 0) / 100).tint(.green)
                if let resting = status.restingHeartRate {
                    Text("Resting \(resting) bpm").font(Theme.font(10)).foregroundStyle(Theme.secondary)
                }
            }
            VStack(spacing: 8) {
                Button(ringing ? "Stop" : "Find watch") {
                    watch.perform(ringing ? "stop-find-watch" : "find-watch")
                    ringing.toggle()
                }
                .buttonStyle(ChipButtonStyle(tint: .orange))
                Button("Sync") { watch.perform("sync-now") }.buttonStyle(ChipButtonStyle(tint: Theme.cyan))
            }
            .frame(width: 84)
        }
    }

    private func card<Content: View>(_ title: String, _ symbol: String, _ tint: Color,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: symbol).font(Theme.font(10, .bold)).foregroundStyle(tint)
            content()
            Spacer(minLength: 0)
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Rounded(radius: 18, scale: cornerScale).fill(Theme.card))
    }

    private func value(_ text: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(text).font(Theme.font(24, .bold).monospacedDigit())
            Text(unit).font(Theme.font(11, .semibold)).foregroundStyle(Theme.secondary)
        }
    }
}
