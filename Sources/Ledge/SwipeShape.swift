import AppKit
import SwiftUI

/// Draw a shape by swiping. A see-through layer covers the screen, you drag a closed outline on it, and the panel
/// takes the matching shape and size. Armed from Settings or the menu bar, or by holding ⌥ when the mode is on.
final class SwipeShapeController {
    private let model: NotchModel
    private var overlay: NSPanel?
    private var canvas: SwipeCanvas?
    private var timer: Timer?
    private var armedAt = Date()
    private var startedByKey = false

    init(model: NotchModel) {
        self.model = model
        // Reading the modifier keys needs no permission, unlike listening for key presses.
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.poll() }
        timer?.tolerance = 0.03
    }

    private func poll() {
        let option = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.option]
        if overlay == nil {
            guard option, UserDefaults.standard.bool(forKey: SettingsKey.swipeShape), !model.isLocked,
                  NSEvent.pressedMouseButtons == 0 else { return }
            arm(viaKey: true)
        } else if startedByKey, !option, canvas?.isDrawing != true {
            disarm()                // ⌥ was let go before a stroke began
        } else if !startedByKey, Date().timeIntervalSince(armedAt) > 12, canvas?.isDrawing != true {
            disarm()
        }
    }

    func arm(viaKey: Bool = false) {
        guard overlay == nil, !model.isLocked,
              let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
                ?? NSScreen.main else { return }
        let panel = SwipePanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 5)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let canvas = SwipeCanvas(frame: NSRect(origin: .zero, size: screen.frame.size))
        canvas.onFinish = { [weak self] stroke in self?.finish(stroke) }
        canvas.onCancel = { [weak self] in self?.disarm() }
        panel.contentView = canvas
        panel.setFrame(screen.frame, display: true)
        panel.orderFrontRegardless()
        panel.makeKey()
        NSCursor.crosshair.push()
        overlay = panel
        self.canvas = canvas
        armedAt = Date()
        startedByKey = viaKey
    }

    /// Development aid for `--swipe-test`.
    var debugOverlayShown: Bool { overlay?.isVisible == true }
    func debugFinish(_ stroke: [CGPoint]) { finish(stroke) }

    private func disarm() {
        guard overlay != nil else { return }
        NSCursor.pop()
        overlay?.orderOut(nil)
        overlay = nil
        canvas = nil
    }

    private func finish(_ stroke: [CGPoint]) {
        disarm()
        guard let result = ShapeRecognizer.recognize(stroke) else {
            model.system.show(.alert(symbol: "scribble", title: "Draw a closed shape",
                                     detail: "Swipe a loop that ends where it began"), for: 3)
            return
        }
        apply(result)
    }

    /// Switches to the recognised tool and sizes it to the stroke. The panel still hangs from the top of the screen.
    private func apply(_ result: ShapeRecognizer.Result) {
        let kind: ShapeKind, up: Bool, points: [Double]
        switch result.shape {
        case .pill: (kind, up, points) = (.pill, false, [])
        case .square: (kind, up, points) = (.square, false, [])
        case .triangle(let isUp): (kind, up, points) = (.triangle, isUp, [])
        case .drawn(let outline): (kind, up, points) = (.drawn, false, outline)
        }
        var crops = CropStore.decode(CropStore.current)
        var crop = crops[kind.rawValue] ?? .standard(kind, content: model.openSize)
        crop.width = min(max(result.size.width, Crop.widthRange.lowerBound), Crop.widthRange.upperBound)
        crop.height = min(max(result.size.height, Crop.heightRange.lowerBound), Crop.heightRange.upperBound)
        crop.up = up
        if kind == .drawn { crop.points = points }
        crops[kind.rawValue] = crop
        UserDefaults.standard.set(CropStore.encode(crops), forKey: SettingsKey.crops)
        UserDefaults.standard.set(kind.rawValue, forKey: SettingsKey.shape)

        // Show the result for a moment.
        model.setPreview(.open)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [model] in model.setPreview(nil) }
    }
}

private final class SwipePanel: NSPanel {
    override var canBecomeKey: Bool { true }        // so Escape works
}

/// Collects the stroke and shows it as it is drawn.
private final class SwipeCanvas: NSView {
    var onFinish: ([CGPoint]) -> Void = { _ in }
    var onCancel: () -> Void = {}
    private(set) var isDrawing = false
    private var stroke: [CGPoint] = []
    private let line = CAShapeLayer()

    override var isFlipped: Bool { true }           // y grows downward, as the recognizer expects
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.18).cgColor
        line.strokeColor = NSColor.white.cgColor
        line.fillColor = NSColor.white.withAlphaComponent(0.08).cgColor
        line.lineWidth = 3
        line.lineCap = .round
        line.lineJoin = .round
        line.shadowOpacity = 0.6
        line.shadowRadius = 4
        layer?.addSublayer(line)

        let hint = CATextLayer()
        hint.string = "Swipe a closed shape: circle, triangle, square or any outline.  Esc cancels."
        hint.fontSize = 13
        hint.foregroundColor = NSColor.white.cgColor
        hint.alignmentMode = .center
        hint.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        hint.frame = CGRect(x: 0, y: frame.height - 90, width: frame.width, height: 20)
        layer?.addSublayer(hint)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        isDrawing = true
        stroke = [convert(event.locationInWindow, from: nil)]
        redraw()
    }

    override func mouseDragged(with event: NSEvent) {
        stroke.append(convert(event.locationInWindow, from: nil))
        redraw()
    }

    override func mouseUp(with event: NSEvent) {
        isDrawing = false
        onFinish(stroke)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel() } else { super.keyDown(with: event) }
    }

    override func rightMouseDown(with event: NSEvent) { onCancel() }

    private func redraw() {
        let path = CGMutablePath()
        if let first = stroke.first {
            path.move(to: first)
            for p in stroke.dropFirst() { path.addLine(to: p) }
        }
        line.path = path
    }
}
