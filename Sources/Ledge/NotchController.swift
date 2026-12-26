import AppKit
import SwiftUI
import Combine

final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
    }
    override var canBecomeKey: Bool { true }
    // Allow the panel to sit over the menu bar instead of being pushed below it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the panel and decides when it opens and closes.
final class NotchController {
    private let model: NotchModel
    private let panel = NotchPanel()
    private var timer: Timer?
    private var lockScreen: LockScreenController?
    private var hoverStart: Date?
    private var leaveStart: Date?
    private var pinned = false
    private var wasMouseDown = false
    private var dragCountAtMouseDown = 0

    private let margin: CGFloat = 20

    init(model: NotchModel) {
        SettingsKey.registerDefaults()
        self.model = model
        let host = FirstClickHostingView(rootView: NotchRootView(model: model, media: model.media, power: model.power,
                                                                  assistant: model.assistant, system: model.system,
                                                                  focus: model.focus, privacy: model.privacy,
                                                                  transfers: model.transfers, cloud: model.cloud,
                                                                  store: model.store))
        host.sizingOptions = []
        panel.contentView = host
        model.setPreview = { [weak self] preview in
            guard let self else { return }
            self.model.preview = preview
            switch preview {
            case .open: self.open()
            case .closed: if self.model.isOpen { self.close() }
            case nil: break
            }
        }
        layout()
        panel.orderFrontRegardless()
        model.showBrief = { [weak self] in self?.showBrief() }
        let lockScreen = LockScreenController(model: model)
        lockScreen.onLockChange = { [weak self] locked in
            guard let self, locked else { return }
            // Shut the full panel, which also stops the camera if the mirror was open.
            self.model.preview = nil
            self.model.showsBrief = false
            self.model.sectionID = nil
            if self.model.isOpen { self.close() }
            self.panel.ignoresMouseEvents = true
        }
        if model.isLocked { panel.ignoresMouseEvents = true }
        self.lockScreen = lockScreen
        watchForMorning()

        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.styleChanged() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.layout() }

        // Polling the pointer needs no Accessibility permission and also works during drags.
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The built-in notched display if there is one, otherwise the main screen.
    /// Cached by `layout()` because `tick()` runs many times a second.
    private var screenFrame = NSRect.zero

    private func layout() {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first
        else { return }
        screenFrame = screen.frame
        model.hasNotch = screen.safeAreaInsets.top > 0
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        if menuBar > 0 { model.menuBarHeight = menuBar }        // zero while the menu bar is hidden
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            model.notchSize = CGSize(width: screen.frame.width - left.width - right.width,
                                     height: screen.safeAreaInsets.top)
        } else {
            model.notchSize = CGSize(width: 185, height: max(24, screen.frame.maxY - screen.visibleFrame.maxY))
        }
        laidOutDetached = model.detached
        laidOutBox = model.panelSize
        let size = CGSize(width: model.panelSize.width + margin * 2,
                          height: model.topOffset + model.panelSize.height + margin)
        panel.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
    }

    /// For a cropped panel only the shape counts, not the empty corners of its bounding box.
    private func insideShape(_ mouse: NSPoint) -> Bool {
        guard model.shapeKind != .notch else { return true }
        let box = model.panelSize
        let point = CGPoint(x: mouse.x - (screenFrame.midX - box.width / 2),
                            y: screenFrame.maxY - model.topOffset - mouse.y)
        if point.y < 0 { return true }          // the strip above a floating panel still counts
        return model.crop.path(model.shapeKind, in: CGRect(origin: .zero, size: box)).contains(point)
    }

    private var laidOutDetached = false
    private var laidOutBox = CGSize.zero

    private func styleChanged() {
        guard model.detached != laidOutDetached || model.panelSize != laidOutBox else { return }
        layout()
    }

    /// The area currently drawn, in screen coordinates.
    private var activeRect: NSRect {
        let above = model.isOpen ? model.topOffset : 0
        let size = model.isOpen ? model.panelSize : model.closedSize
        // Open, the gap above a floating panel counts too; closed, only the pill itself does.
        // +1 so a pointer pushed against the very top edge still counts as inside.
        return NSRect(x: screenFrame.midX - size.width / 2,
                      y: screenFrame.maxY - (model.isOpen ? 0 : model.topOffset) - size.height - above,
                      width: size.width, height: size.height + above + 1)
    }

    private func tick() {
        // Nothing may open behind the lock screen, where the pointer still moves.
        if model.isLocked { return }
        let mouse = NSEvent.mouseLocation
        let mouseDown = NSEvent.pressedMouseButtons & 1 != 0
        // The drag pasteboard lives in another process, so only ask it while a button is held.
        var draggingFile = false
        if mouseDown {
            let dragPasteboard = NSPasteboard(name: .drag)
            if !wasMouseDown { dragCountAtMouseDown = dragPasteboard.changeCount }
            draggingFile = dragPasteboard.changeCount != dragCountAtMouseDown
                && dragPasteboard.types?.contains(.fileURL) == true
        }
        wasMouseDown = mouseDown
        var inside = activeRect.contains(mouse) && (!model.isOpen || insideShape(mouse))
        if !model.isOpen && model.bubble != nil {
            let pill = activeRect, side = model.closedSize.height, offset = model.bubbleOffset
            inside = inside || NSRect(x: pill.maxX + offset.x, y: pill.maxY - 1 - offset.y - side,
                                      width: side, height: side).contains(mouse)
        }
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }

        if model.preview != nil { leaveStart = nil; return }

        if let until = briefUntil {
            // Stays up for a while by itself; touching it or clicking elsewhere hands control back.
            if Date() < until && !inside && !mouseDown && model.isOpen { return }
            briefUntil = nil
            if !inside && model.isOpen { close(); return }
        }

        if !model.isOpen {
            if draggingFile && activeRect.insetBy(dx: -40, dy: -30).contains(mouse) {
                model.show(.shelf, .nextcloud)
                open()
            } else if inside && !mouseDown && UserDefaults.standard.bool(forKey: SettingsKey.openOnHover) {
                let start = hoverStart ?? Date()
                hoverStart = start
                if Date().timeIntervalSince(start) >= UserDefaults.standard.double(forKey: SettingsKey.hoverDelay) { open() }
            } else {
                hoverStart = nil
            }
            return
        }

        if inside {
            pinned = false
            leaveStart = nil
        } else if pinned || mouseDown || model.isDropTargeted || (model.isTyping && panel.isKeyWindow) {
            // A click elsewhere dismisses a panel opened from the menu bar.
            if pinned && mouseDown { close() }
            leaveStart = nil
        } else {
            let start = leaveStart ?? Date()
            leaveStart = start
            if Date().timeIntervalSince(start) >= 0.35 { close() }
        }
    }

    func openPinned() {
        pinned = true
        open()
    }

    // MARK: Morning brief

    /// The first time each morning that the Mac wakes, unlocks or starts Ledge.
    private func watchForMorning() {
        guard !CommandLine.arguments.contains("--snapshot") else { return }
        let check: (Notification) -> Void = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.briefIfDue() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification,
                                                          object: nil, queue: .main, using: check)
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"),
                                                            object: nil, queue: .main, using: check)
        check(Notification(name: NSWorkspace.screensDidWakeNotification))
    }

    private func briefIfDue() {
        let today = Calendar.current.startOfDay(for: .now).timeIntervalSince1970
        guard !model.isLocked, UserDefaults.standard.bool(forKey: SettingsKey.morningBrief),
              (5..<12).contains(Calendar.current.component(.hour, from: .now)),
              UserDefaults.standard.double(forKey: SettingsKey.briefDay) != today else { return }
        UserDefaults.standard.set(today, forKey: SettingsKey.briefDay)
        showBrief()
    }

    private var briefUntil: Date?

    func showBrief() {
        model.showsBrief = true
        briefUntil = Date().addingTimeInterval(15)
        openPinned()
    }

    private func open() {
        guard !model.isOpen else { return }
        hoverStart = nil
        leaveStart = nil
        if UserDefaults.standard.bool(forKey: SettingsKey.haptics) {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) { model.isOpen = true }
        model.calendar.refresh()
    }

    private func close() {
        pinned = false
        leaveStart = nil
        panel.ignoresMouseEvents = true
        model.isTyping = false
        if panel.isKeyWindow {          // hand the keyboard back to whatever the user was doing
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { model.isOpen = false }
        briefUntil = nil
        model.showsBrief = false
    }

    // MARK: Development snapshots

    /// Shows the lock screen window for a few seconds without locking, to check that it appears.
    func previewLockScreen(seconds: Double, render: URL) {
        lockScreen?.setLocked(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            self?.lockScreen?.render(to: render)
            fflush(stdout)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.lockScreen?.setLocked(false)
            NSApp.terminate(nil)
        }
    }

    func snapshot(to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        timer?.invalidate()
        var steps: [(String, () -> Void)] = [("closed", {})]
        steps.append(("split", { [model] in model.system.show(.volume(level: 0.6, muted: false), for: 30) }))
        steps.append(("headphones", { [model] in model.system.show(.headphones(name: "Wireless Headphones", battery: "L 90% R 85%"), for: 5) }))
        steps.append(("done", { [model] in model.system.show(.done(name: "holiday-photos.zip"), for: 4) }))
        steps.append(("alert", { [model] in model.system.show(.alert(symbol: "heart.fill", title: "High heart rate", detail: "128 bpm"), for: 4) }))
        steps.append(("charging", { [model] in model.system.show(.charging(level: 64), for: 1.9) }))
        steps.append(("focusring", { [model] in model.system.show(.brightness(level: 0), for: 0.1); model.focus.start() }))
        for (i, section) in model.store.sections.enumerated() {
            steps.append(("section\(i)", { [model] in model.select(section); model.isOpen = true }))
        }
        steps.append(("brief", { [model] in model.showsBrief = true; model.isOpen = true }))
        func run(_ index: Int) {
            guard index < steps.count else { return NSApp.terminate(nil) }
            steps[index].1()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
                if let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: directory.appendingPathComponent("\(steps[index].0).png"))
                }
                run(index + 1)
            }
        }
        run(0)
    }
}
