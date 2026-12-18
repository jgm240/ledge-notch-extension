import SwiftUI

struct Artwork: View {
    let image: NSImage?
    let side: CGFloat
    @Environment(\.cornerScale) private var cornerScale

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [Theme.violet.opacity(0.5), Theme.pink.opacity(0.35)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note").font(.system(size: side * 0.4, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(width: side, height: side)
        .clipShape(Rounded(radius: side * 0.2, scale: cornerScale))
    }
}

/// Bars animated by Core Animation, so they cost the app no CPU while music plays.
struct Equalizer: NSViewRepresentable {
    var color = NSColor.systemPink

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        view.wantsLayer = true
        for i in 0..<4 {
            let bar = CALayer()
            bar.cornerRadius = 1.25
            bar.frame = CGRect(x: CGFloat(i) * 4.5, y: 1, width: 2.5, height: 14)
            let bounce = CABasicAnimation(keyPath: "transform.scale.y")
            bounce.fromValue = 0.25
            bounce.toValue = 1
            bounce.duration = 0.3 + Double(i % 3) * 0.11
            bounce.autoreverses = true
            bounce.repeatCount = .infinity
            bounce.isRemovedOnCompletion = false
            bar.add(bounce, forKey: "bounce")
            view.layer?.addSublayer(bar)
        }
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        view.layer?.sublayers?.forEach { $0.backgroundColor = color.cgColor }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        CGSize(width: 16, height: 16)
    }
}

/// Progress bar that thickens under the pointer and can be dragged to seek.
private struct Scrubber: View {
    let fraction: Double
    let color: Color
    let seek: (Double) -> Void
    @State private var hovering = false
    @State private var dragged: Double?

    var body: some View {
        GeometryReader { bar in
            let shown = min(max(dragged ?? fraction, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16))
                Capsule().fill(color).frame(width: max(bar.size.width * shown, 5))
            }
            .frame(height: hovering || dragged != nil ? 8 : 5)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { dragged = $0.location.x / bar.size.width }
                .onEnded { value in
                    seek(min(max(value.location.x / bar.size.width, 0), 1))
                    dragged = nil
                })
        }
        .frame(height: 10)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

struct MediaView: View {
    @ObservedObject var media: MediaController

    var body: some View {
        if let track = media.track { player(track) } else { empty }
    }

    private func player(_ track: Track) -> some View {
        HStack(spacing: 18) {
            Button(action: media.openPlayer) {
                Artwork(image: media.artwork, side: 112)
                    .shadow(color: media.accent.opacity(0.55), radius: 16, y: 6)
                    .overlay(alignment: .bottomTrailing) { badge(track) }
                    .scaleEffect(track.isPlaying ? 1 : 0.93)
                    .animation(.spring(response: 0.4, dampingFraction: 0.65), value: track.isPlaying)
            }
            .buttonStyle(.plain)
            .help("Open \(track.appName)")

            VStack(alignment: .leading, spacing: 5) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title).font(Theme.font(14, .bold)).lineLimit(1)
                    Text(track.artist.isEmpty ? track.appName : track.artist)
                        .font(Theme.font(12, .medium)).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                controls(track)
            }
        }
    }

    @ViewBuilder
    private func controls(_ track: Track) -> some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let elapsed = track.elapsed(at: context.date)
            if track.duration > 0 {
                VStack(spacing: 0) {
                    Scrubber(fraction: elapsed / track.duration, color: media.accent) {
                        media.seek(to: $0 * track.duration)
                    }
                    HStack {
                        Text(time(elapsed))
                        Spacer()
                        Text("−" + time(track.duration - elapsed))
                    }
                    .font(Theme.font(9, .medium).monospacedDigit()).foregroundStyle(Theme.secondary)
                }
            } else {
                Color.clear.frame(height: 22)
            }
        }
        HStack(spacing: 14) {
            Button(action: media.previous) { Image(systemName: "backward.fill").font(.system(size: 14)) }
                .buttonStyle(GlowButtonStyle())
            Button(action: media.playPause) {
                Image(systemName: track.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 14, weight: .bold))
            }
            .buttonStyle(GlowButtonStyle(size: 34, filled: true))
            Button(action: media.next) { Image(systemName: "forward.fill").font(.system(size: 14)) }
                .buttonStyle(GlowButtonStyle())
        }
        .frame(maxWidth: .infinity)
    }

    /// The icon of whichever app is playing, pinned to the corner of the cover.
    @ViewBuilder
    private func badge(_ track: Track) -> some View {
        if let url = track.appURL {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable().frame(width: 30, height: 30)
                .shadow(color: .black.opacity(0.5), radius: 3)
                .offset(x: 8, y: 6)
        }
    }

    private var empty: some View {
        HStack(spacing: 18) {
            Artwork(image: nil, side: 112)
            VStack(alignment: .leading, spacing: 8) {
                Text("Nothing playing").font(Theme.font(15, .bold))
                Text(media.unavailable
                     ? "This version of macOS no longer shares Now Playing."
                     : "Whatever plays on your Mac shows up here.")
                    .font(Theme.font(11)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Button("Music") { open("com.apple.Music") }
                    Button("Spotify") { open("com.spotify.client") }
                    Button("YouTube") { NSWorkspace.shared.open(URL(string: "https://www.youtube.com")!) }
                }
                .buttonStyle(ChipButtonStyle())
            }
        }
    }

    private func open(_ bundleID: String) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    private func time(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }
}
