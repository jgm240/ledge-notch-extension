import SwiftUI

enum SettingsKey {
    static let openOnHover = "openOnHover"
    static let hoverDelay = "hoverDelay"
    static let liveActivity = "liveActivity"
    static let haptics = "haptics"
    static let cornerRadius = "cornerRadius"
    static let closedCornerRadius = "closedCornerRadius"
    static let detached = "detached"
    static let split = "split"
    static let levelPopups = "levelPopups"
    static let headphonePopups = "headphonePopups"
    static let transfers = "transfers"
    static let privacyDot = "privacyDot"
    static let showOpenVAMic = "showOpenVAMic"
    static let watchAlerts = "watchAlerts"
    static let heartLimit = "heartLimit"
    static let morningBrief = "morningBrief"
    static let briefDay = "briefDay"
    static let lockScreen = "lockScreen"
    static let shape = "shape"
    static let crops = "crops2"
    static let swipeShape = "swipeShape"
    static let lockMedia = "lockMedia"
    static let focusMinutes = "focusMinutes"
    static let breakMinutes = "breakMinutes"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: Dictionary(uniqueKeysWithValues:
            LockSection.allCases.map { ($0.key, $0.enabledByDefault as Any) }))
        UserDefaults.standard.register(defaults: [
            openOnHover: true, hoverDelay: 0.15, liveActivity: true, haptics: true, cornerRadius: Corner.standard,
            closedCornerRadius: Corner.closedStandard,
            detached: false, split: true, levelPopups: true, headphonePopups: true,
            transfers: true, privacyDot: true, showOpenVAMic: false, watchAlerts: true, heartLimit: 120,
            morningBrief: true, "cloudFolder": "Ledge", focusMinutes: 25, breakMinutes: 5, lockScreen: true, swipeShape: false,
        ])
    }
}

/// Which state Settings is holding the notch in, so a change can be seen while dragging.
enum NotchPreview { case open, closed }

/// Something the closed notch can show beside the camera (or in the floating pill).
enum LiveActivity: Equatable {
    case notice(Notice), assistant, focus(end: Date, resting: Bool), timer(Date), music, transfer(Transfer), sensor(SensorUse)
}

final class NotchModel: ObservableObject {
    @Published var isOpen = false
    /// While the screen is locked the full panel stays shut; see LockScreen.swift.
    var isLocked = false
    /// The open section; nil means the first one.
    @Published var sectionID: UUID?
    @Published var showsBrief = false
    @Published var isDropTargeted = false
    /// Size of the physical (or simulated) notch.
    @Published var notchSize = CGSize(width: 185, height: 32)
    @Published var hasNotch = true
    @Published var menuBarHeight: CGFloat = 34
    @Published var isTyping = false
    /// Holds the panel open or closed while a setting that changes its look is being adjusted.
    @Published var preview: NotchPreview?
    var setPreview: (NotchPreview?) -> Void = { _ in }

    let media = MediaController()
    let shelf = ShelfStore()
    let calendar = CalendarService()
    let power = PowerMonitor()
    let system = SystemMonitor()
    let watch = WatchService()
    let assistant = OpenVAClient()
    let focus = FocusService()
    let privacy = PrivacyMonitor()
    let transfers = TransferMonitor()
    let cloud = CloudStore()
    let store = SectionStore()
    var openSettings: () -> Void = {}
    var showBrief: () -> Void = {}
    private var pausedForBreak = false

    init() {
        transfers.onFinish = { [weak self] name in
            guard UserDefaults.standard.bool(forKey: SettingsKey.transfers) else { return }
            self?.system.show(.done(name: name), for: 3)
        }
        privacy.onStart = { [weak self] use in self?.system.show(.sensor(use), for: 3) }
        watch.onAlert = { [weak self] symbol, title, detail in
            self?.system.show(.alert(symbol: symbol, title: title, detail: detail), for: 8)
        }
        focus.onPhase = { [weak self] phase in self?.focusChanged(to: phase) }
        cloud.onDone = { [weak self] name in self?.system.show(.done(name: name), for: 3) }
        cloud.onError = { [weak self] problem in
            self?.system.show(.alert(symbol: "exclamationmark.triangle.fill", title: "Not sent", detail: problem), for: 6)
        }
    }

    private func focusChanged(to phase: FocusService.Phase) {
        let playing = media.track?.isPlaying == true
        if phase == .rest {
            pausedForBreak = playing
            if playing { media.playPause() }
            system.show(.alert(symbol: "cup.and.saucer.fill", title: "Break time", detail: "Stretch a little"), for: 4)
        } else {
            if pausedForBreak && !playing { media.playPause() }
            pausedForBreak = false
        }
    }

    var section: PanelSection {
        store.sections.first { $0.id == sectionID } ?? store.sections.first ?? PanelSection.defaults[0]
    }

    func select(_ section: PanelSection) {
        showsBrief = false
        sectionID = section.id
    }

    /// Opens the first section holding one of these widgets. A section already showing one stays.
    func show(_ kinds: WidgetKind...) {
        showsBrief = false
        if kinds.contains(where: section.contains) { return }
        for kind in kinds {
            if let match = store.sections.first(where: { $0.contains(kind) }) { sectionID = match.id; return }
        }
    }

    /// Files dropped on the panel go to Nextcloud if that's what is showing, and otherwise to the shelf.
    func drop(_ providers: [NSItemProvider]) -> Bool {
        if !showsBrief && section.contains(.nextcloud) && !section.contains(.shelf) { return cloud.add(providers: providers) }
        if !store.sections.contains(where: { $0.contains(.shelf) }) && store.sections.contains(where: { $0.contains(.nextcloud) }) {
            show(.nextcloud)
            return cloud.add(providers: providers)
        }
        show(.shelf)
        return shelf.add(providers: providers)
    }

    static let bubbleGap: CGFloat = 7

    var detached: Bool { UserDefaults.standard.bool(forKey: SettingsKey.detached) }
    var openSize: CGSize { CGSize(width: 640, height: detached ? 218 : 208) }
    /// The floating style hangs below the menu bar, clear of the camera housing.
    var topOffset: CGFloat { detached ? (hasNotch ? max(notchSize.height, menuBarHeight) + 5 : 6) : 0 }

    /// Where the split bubble sits: its left edge from the pill's right edge, its top from the pill's top.
    /// A floating pill has room beside it. Beside a notch is the menu bar, so there it hangs underneath.
    var bubbleOffset: CGPoint {
        detached ? CGPoint(x: Self.bubbleGap, y: 0)
            : CGPoint(x: -closedSize.height - 6, y: max(notchSize.height, menuBarHeight) + 5)
    }

    /// Most important first: the first fills the closed notch, the second goes in the split bubble.
    var activities: [LiveActivity] {
        // The wings are where the closed corners show, so bring them out while previewing.
        if preview == .closed { return [.music] }
        var list: [LiveActivity] = []
        if let notice = system.notice {
            list.append(.notice(notice))
        } else if power.justPluggedIn {
            list.append(.notice(.charging(level: power.level ?? 0)))
        }
        guard UserDefaults.standard.bool(forKey: SettingsKey.liveActivity) else { return list }
        if assistant.busy { list.append(.assistant) }
        if focus.phase != .off { list.append(.focus(end: focus.end, resting: focus.phase == .rest)) }
        if let timer = assistant.timers.first { list.append(.timer(timer.end)) }
        if media.track?.isPlaying == true { list.append(.music) }
        // After music, so that while something plays the progress ring sits in the split bubble.
        if let upload = cloud.current {
            list.append(.transfer(upload))
        } else if let transfer = transfers.current, UserDefaults.standard.bool(forKey: SettingsKey.transfers) {
            list.append(.transfer(transfer))
        }
        // On its own only when nothing else is showing; otherwise it is a dot on the pill.
        if list.isEmpty && privacy.use.active { list.append(.sensor(privacy.use)) }
        return list
    }

    var bubble: LiveActivity? {
        let list = activities
        return list.count > 1 && UserDefaults.standard.bool(forKey: SettingsKey.split) ? list[1] : nil
    }

    /// Width of each side section beside a real notch.
    func wingWidth(_ activity: LiveActivity) -> CGFloat {
        switch activity {
        case .notice(.headphones), .notice(.alert), .notice(.done), .notice(.sensor): 150
        case .notice(.volume), .notice(.brightness): 80
        default: 44
        }
    }

    var closedSize: CGSize {
        let activity = activities.first
        if detached {
            let width: CGFloat = switch activity {
            case nil: 132
            case .notice(.headphones), .notice(.alert), .notice(.done), .notice(.sensor): 300
            default: 190
            }
            return CGSize(width: width, height: 30)
        }
        return CGSize(width: notchSize.width + (activity.map { wingWidth($0) * 2 } ?? 0), height: notchSize.height)
    }
}
