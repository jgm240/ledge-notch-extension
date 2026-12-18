import AppKit
import EventKit
import SwiftUI

/// Puts a window in a space above the lock screen. This uses the private SkyLight framework;
/// macOS offers no public way to draw there.
private enum LockSpace {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias SetLevel = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindows = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        dlsym(handle, name).map { unsafeBitCast($0, to: T.self) }
    }

    private static var space: (connection: Int32, id: Int32)? = {
        guard let main = symbol("SLSMainConnectionID", MainConnection.self),
              let create = symbol("SLSSpaceCreate", Create.self),
              let level = symbol("SLSSpaceSetAbsoluteLevel", SetLevel.self),
              let show = symbol("SLSShowSpaces", Show.self) else { return nil }
        let connection = main()
        let id = create(connection, 1, 0)
        _ = level(connection, id, 400)          // above the lock screen's own contents
        _ = show(connection, [id] as CFArray)
        return (connection, id)
    }()

    /// Returns false when this macOS no longer offers what is needed.
    static func add(_ window: NSWindow) -> Bool {
        guard let space, let add = symbol("SLSSpaceAddWindowsAndRemoveFromSpaces", AddWindows.self) else { return false }
        _ = add(space.connection, space.id, [window.windowNumber] as CFArray, 7)
        return true
    }
}

private final class LockPanel: NSPanel {
    override var canBecomeKey: Bool { false }       // the keyboard stays with the password field
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The things that can be allowed onto the lock screen. Files, OpenVA and the camera are deliberately not
/// among them: they would let someone act on the Mac without the password.
enum LockSection: String, CaseIterable {
    case media, battery, timers, levels, weather, calendar, watch

    /// The media key predates the other switches, so it keeps its name.
    var key: String { self == .media ? SettingsKey.lockMedia : "lock." + rawValue }
    /// Calendar and health data are personal, so they start off.
    var enabledByDefault: Bool { self != .calendar && self != .watch }
    var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    var title: String {
        switch self {
        case .media: "What's playing, with controls"
        case .battery: "Battery"
        case .timers: "Focus and timer countdowns"
        case .levels: "Volume and brightness"
        case .weather: "Weather"
        case .calendar: "Next calendar event"
        case .watch: "Watch: heart rate, steps and battery"
        }
    }
}

final class LockState: ObservableObject {
    @Published var expanded = false
}

/// Shows the restricted extension while the screen is locked. It is a window of its own, so nothing
/// from the full panel can appear there.
final class LockScreenController {
    private let model: NotchModel
    private var panel: NSPanel?
    private let state = LockState()
    private var hoverTimer: Timer?
    private var leftAt: Date?
    private var screenFrame = NSRect.zero
    var onLockChange: (Bool) -> Void = { _ in }

    init(model: NotchModel) {
        self.model = model
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) {
            [weak self] _ in self?.setLocked(true)
        }
        center.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) {
            [weak self] _ in self?.setLocked(false)
        }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        if session?["CGSSessionScreenIsLocked"] as? Bool == true { setLocked(true) }
    }

    /// Development aid for `--lock-preview`.
    func render(to url: URL) {
        guard let view = panel?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return print("lock window: not created")
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("lock window: created, number \(panel?.windowNumber ?? 0)")
    }

    func setLocked(_ locked: Bool) {
        model.isLocked = locked
        onLockChange(locked)
        panel?.orderOut(nil)
        panel = nil
        hoverTimer?.invalidate()
        state.expanded = CommandLine.arguments.contains("--lock-expanded")
        leftAt = nil
        guard locked, UserDefaults.standard.bool(forKey: SettingsKey.lockScreen),
              let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first
        else { return }

        screenFrame = screen.frame
        model.calendar.refresh()
        model.watch.refresh()

        let panel = LockPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let host = ClickThroughHostingView(rootView: LockView(model: model, state: state, media: model.media,
                                                              power: model.power, system: model.system,
                                                              focus: model.focus, assistant: model.assistant,
                                                              calendar: model.calendar, watch: model.watch))
        host.sizingOptions = []
        panel.contentView = host
        // Room for the fully expanded extension; the unused part is transparent and ignores the mouse.
        let size = CGSize(width: LockView.width, height: model.topOffset + model.notchSize.height
                          + LockView.mediaHeight + LockView.cardsHeight)
        panel.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        panel.ignoresMouseEvents = true
        if LockSpace.add(panel) { self.panel = panel } else { panel.orderOut(nil); return }

        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in self?.hover() }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    /// Opens the extension while the pointer is over it. The pointer is polled, as for the full panel.
    private func hover() {
        guard let panel, !CommandLine.arguments.contains("--lock-expanded") else { return }
        let size = LockView.size(model: model, media: model.media, expanded: state.expanded)
        let mouse = NSEvent.mouseLocation
        // Open, the gap above a floating extension counts too.
        let top = screenFrame.maxY - (state.expanded ? 0 : model.topOffset)
        let bottom = screenFrame.maxY - model.topOffset - size.height
        let inside = NSRect(x: screenFrame.midX - size.width / 2, y: bottom,
                            width: size.width, height: top - bottom + 1).contains(mouse)
        panel.ignoresMouseEvents = !inside
        if inside {
            leftAt = nil
            if !state.expanded {
                model.calendar.refresh()
                model.watch.refresh()
                withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) { state.expanded = true }
            }
        } else if state.expanded {
            let since = leftAt ?? Date()
            leftAt = since
            if Date().timeIntervalSince(since) > 0.35 {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { state.expanded = false }
            }
        }
    }
}

/// What may be seen and done without unlocking: only the sections switched on in Settings.
struct LockView: View {
    static let width: CGFloat = 440
    static let mediaHeight: CGFloat = 64
    static let cardsHeight: CGFloat = 74

    @ObservedObject var model: NotchModel
    @ObservedObject var state: LockState
    @ObservedObject var media: MediaController
    @ObservedObject var power: PowerMonitor
    @ObservedObject var system: SystemMonitor
    @ObservedObject var focus: FocusService
    @ObservedObject var assistant: OpenVAClient
    @ObservedObject var calendar: CalendarService
    @ObservedObject var watch: WatchService
    @Environment(\.cornerScale) private var cornerScale

    private var track: Track? { LockSection.media.isOn ? media.track : nil }
    private var showsCards: Bool { LockSection.weather.isOn || LockSection.calendar.isOn || LockSection.watch.isOn }

    static func size(model: NotchModel, media: MediaController, expanded: Bool) -> CGSize {
        let notch = model.notchSize
        guard expanded else { return CGSize(width: notch.width + 100, height: notch.height) }
        var height = notch.height
        if LockSection.media.isOn && media.track != nil { height += mediaHeight }
        if LockSection.weather.isOn || LockSection.calendar.isOn || LockSection.watch.isOn { height += cardsHeight }
        // With nothing to add, opening still widens the pill a little.
        return CGSize(width: width, height: max(height, notch.height + 10))
    }

    var body: some View {
        let detached = model.detached
        let size = Self.size(model: model, media: media, expanded: state.expanded)
        let shape = NotchShape(topRadius: detached ? 0 : 8, bottomRadius: state.expanded ? 26 : 14, detached: detached)

        VStack(spacing: 0) {
            status.frame(height: model.notchSize.height)
            if state.expanded {
                if let track { player(track) }
                if showsCards { cards }
            }
        }
        .padding(.horizontal, state.expanded ? 24 : 16)
        .frame(width: size.width, height: size.height, alignment: .top)
        .background(shape.fill(.black))
        .clipShape(shape)
        .foregroundStyle(.white)
        .padding(.top, model.topOffset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    /// Left of the camera: the lock, or the cover while collapsed. Right: whatever matters most now.
    private var status: some View {
        HStack {
            if !state.expanded, let track, track.isPlaying {
                Artwork(image: media.artwork, side: model.notchSize.height - 12)
            } else {
                Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
            Spacer()
            trailing.font(Theme.font(11, .semibold).monospacedDigit())
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if LockSection.levels.isOn, case .volume(let level, let muted) = system.notice {
            Label("\(muted ? 0 : Int(level * 100))%", systemImage: "speaker.wave.2.fill")
        } else if LockSection.levels.isOn, case .brightness(let level) = system.notice {
            Label("\(Int(level * 100))%", systemImage: "sun.max.fill")
        } else if LockSection.timers.isOn, focus.phase != .off {
            countdown(focus.end, "target")
        } else if LockSection.timers.isOn, let timer = assistant.timers.first {
            countdown(timer.end, "timer")
        } else if !state.expanded, track?.isPlaying == true {
            Equalizer(color: NSColor(media.accent))
        } else if LockSection.battery.isOn, let level = power.level {
            Label("\(level)%", systemImage: power.symbol)
        }
    }

    private func countdown(_ end: Date, _ symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text(end, style: .timer).frame(width: 40, alignment: .trailing)
        }
        .foregroundStyle(.orange)
    }

    private func player(_ track: Track) -> some View {
        HStack(spacing: 12) {
            Artwork(image: media.artwork, side: 46)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).font(Theme.font(12, .bold)).lineLimit(1)
                Text(track.artist).font(Theme.font(11)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(action: media.previous) { Image(systemName: "backward.fill") }.buttonStyle(GlowButtonStyle())
            Button(action: media.playPause) { Image(systemName: track.isPlaying ? "pause.fill" : "play.fill") }
                .buttonStyle(GlowButtonStyle(filled: true))
            Button(action: media.next) { Image(systemName: "forward.fill") }.buttonStyle(GlowButtonStyle())
        }
        .frame(height: Self.mediaHeight)
    }

    private var cards: some View {
        HStack(spacing: 8) {
            if LockSection.weather.isOn {
                card(watch.widget?.weatherSymbol ?? "cloud.sun.fill", Theme.cyan,
                     watch.widget?.temperatureC.map { "\($0)°" } ?? "–", watch.widget?.weatherTitle ?? "Weather")
            }
            if LockSection.calendar.isOn {
                let next = calendar.events.first
                card("calendar", .orange,
                     next.map { $0.isAllDay ? "All day" : $0.startDate.formatted(date: .omitted, time: .shortened) } ?? "–",
                     next?.title ?? (calendar.status == .fullAccess ? "No events" : "No calendar access"))
            }
            if LockSection.watch.isOn {
                let status = watch.status?.connected == true ? watch.status : nil
                card("heart.fill", Theme.pink, status?.heartRate.map { "\($0)" } ?? "–",
                     status.map { "\($0.steps?.formatted() ?? "–") steps · \($0.batteryPercent ?? 0)%" } ?? "Watch away")
            }
        }
        .padding(.bottom, 12)
        .frame(height: Self.cardsHeight, alignment: .bottom)
    }

    private func card(_ symbol: String, _ tint: Color, _ value: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(tint)
                Text(value).font(Theme.font(14, .bold).monospacedDigit())
            }
            Text(detail).font(Theme.font(10)).foregroundStyle(Theme.secondary).lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .background(Rounded(radius: 14, scale: cornerScale).fill(Theme.card))
    }
}
