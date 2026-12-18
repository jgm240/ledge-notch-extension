import SwiftUI

/// What the closed pill shows on its left and right, and what moves into the split bubble.
struct ActivityParts {
    let model: NotchModel
    let media: MediaController
    let artworkSide: CGFloat
    @State private var appeared = false

    @ViewBuilder
    func leading(_ activity: LiveActivity) -> some View {
        switch activity {
        case .notice(.charging): Image(systemName: "bolt.fill").foregroundStyle(.green)
        case .notice(.volume(let level, let muted)):
            Image(systemName: muted || level == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill",
                  variableValue: level)
        case .notice(.brightness): Image(systemName: "sun.max.fill").foregroundStyle(.yellow)
        case .notice(.headphones(let name, _)):
            HStack(spacing: 5) {
                Image(systemName: name.contains("AirPods") ? "airpodspro" : "headphones")
                Text(name).font(Theme.font(11, .semibold)).lineLimit(1)
            }
        case .assistant:
            Image(systemName: "waveform")
                .foregroundStyle(LinearGradient(colors: [Theme.pink, Theme.cyan], startPoint: .leading, endPoint: .trailing))
        case .timer: Image(systemName: "timer").foregroundStyle(.orange)
        case .music: Artwork(image: media.artwork, side: artworkSide)
        case .notice(.done):
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    .symbolEffect(.bounce, options: .repeat(2), value: appeared)
                    .onAppear { appeared = true }
                Text("Done").font(Theme.font(11, .semibold))
            }
        case .notice(.sensor(let use)): Image(systemName: use.camera ? "video.fill" : "mic.fill").foregroundStyle(use.camera ? .green : .orange)
        case .notice(.alert(let symbol, let title, _)):
            HStack(spacing: 5) {
                Image(systemName: symbol).foregroundStyle(Theme.pink)
                Text(title).font(Theme.font(11, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
        case .focus(_, let resting):
            Image(systemName: resting ? "cup.and.saucer.fill" : "target").foregroundStyle(resting ? Theme.cyan : Theme.pink)
        case .transfer: Image(systemName: "arrow.down.doc.fill").foregroundStyle(Theme.cyan)
        case .sensor(let use): Image(systemName: use.camera ? "video.fill" : "mic.fill").foregroundStyle(use.camera ? .green : .orange)
        }
    }

    @ViewBuilder
    func trailing(_ activity: LiveActivity) -> some View {
        switch activity {
        case .notice(.charging(let level)):
            Text("\(level)%").font(Theme.font(11, .semibold)).foregroundStyle(.green)
        case .notice(.volume(let level, let muted)): bar(muted ? 0 : level, .white)
        case .notice(.brightness(let level)): bar(level, .yellow)
        case .notice(.headphones(_, let battery)):
            Text(battery ?? "Connected").font(Theme.font(11, .semibold)).foregroundStyle(.green).lineLimit(1)
        case .assistant: Equalizer(color: NSColor(Theme.cyan))
        case .timer(let end): countdown(end, .orange)
        case .music: Equalizer(color: NSColor(media.accent))
        case .notice(.done(let name)): label(name, Theme.secondary)
        case .notice(.sensor(let use)): label(use.app ?? (use.camera ? "Camera on" : "Mic on"), .white)
        case .notice(.alert(_, _, let detail)): label(detail, Theme.secondary)
        case .focus(let end, let resting): countdown(end, resting ? Theme.cyan : Theme.pink)
        case .transfer(let transfer): ProgressRing(fraction: transfer.fraction).frame(width: 17, height: 17)
        case .sensor(let use): Circle().fill(use.camera ? .green : .orange).frame(width: 7, height: 7)
        }
    }

    private func label(_ text: String, _ tint: Color) -> some View {
        Text(text).font(Theme.font(11, .semibold)).foregroundStyle(tint).lineLimit(1).truncationMode(.middle)
    }

    /// The second activity, squeezed into a circle.
    @ViewBuilder
    func bubble(_ activity: LiveActivity) -> some View {
        switch activity {
        case .timer(let end): countdown(end, .orange)
        case .focus(let end, let resting): countdown(end, resting ? Theme.cyan : Theme.pink)
        case .music: Artwork(image: media.artwork, side: artworkSide)
        case .transfer(let transfer):
            ProgressRing(fraction: transfer.fraction)
                .overlay {
                    if let fraction = transfer.fraction {
                        Text("\(Int(fraction * 100))").font(Theme.font(8, .bold).monospacedDigit())
                    }
                }
                .padding(4)
        default: leading(activity)
        }
    }

    private func countdown(_ end: Date, _ tint: Color) -> some View {
        Text(end, style: .timer).font(Theme.font(10, .semibold).monospacedDigit())
            .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 2)
    }

    private func bar(_ level: Double, _ tint: Color) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.2))
            Capsule().fill(tint).frame(width: 56 * min(max(level, 0), 1))
        }
        .frame(width: 56, height: 5)
        .animation(.easeOut(duration: 0.2), value: level)
    }
}

/// Fills as a transfer progresses; turns on its own when the size is unknown.
struct ProgressRing: View {
    let fraction: Double?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: fraction != nil)) { context in
            ZStack {
                Circle().stroke(.white.opacity(0.18), lineWidth: 2.5)
                Circle().trim(from: 0, to: fraction.map { max($0, 0.02) } ?? 0.3)
                    .stroke(Theme.cyan, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(fraction == nil
                        ? context.date.timeIntervalSinceReferenceDate * 360 : -90))
            }
        }
        .animation(.easeOut(duration: 0.4), value: fraction)
    }
}

/// Liquid that rises to the battery level when the charger goes in.
struct Liquid: View {
    let level: Double
    @State private var rise = 0.0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate * 4
            ZStack {
                Wave(level: rise, phase: phase).fill(Color.green.opacity(0.35))
                Wave(level: rise, phase: phase * 1.4 + 2).fill(Color.green.opacity(0.3))
            }
        }
        .onAppear { withAnimation(.easeOut(duration: 1.4)) { rise = level } }
    }
}

private struct Wave: Shape {
    var level: Double
    var phase: Double

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let surface = rect.maxY - rect.height * level
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for x in stride(from: rect.minX, through: rect.maxX + 4, by: 4) {
            path.addLine(to: CGPoint(x: x, y: surface + sin(x / 22 + phase) * 2.5))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
