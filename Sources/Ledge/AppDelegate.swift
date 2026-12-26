import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var notch: NotchController!
    private var settingsWindow: NSWindow?
    private let model = NotchModel()
    private var swipe: SwipeShapeController!

    func applicationDidResignActive(_ notification: Notification) { model.setPreview(nil) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        // Development aid: lets a snapshot run use a crop without saving it to the real settings.
        if let crops = ProcessInfo.processInfo.environment["LEDGE_CROPS"] {
            var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            arguments[SettingsKey.crops] = crops
            UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        }
        #endif
        model.openSettings = { [weak self] in self?.showSettings() }
        notch = NotchController(model: model)
        swipe = SwipeShapeController(model: model)

        // An accessory app has no visible menu bar, but text fields still need these shortcuts.
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu()
        let editItem = NSMenuItem()
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled",
                                           accessibilityDescription: "Ledge")
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Ledge", action: #selector(openNotch), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Swipe a Shape…", action: #selector(swipeShape), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Ledge", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu

        #if DEBUG
        // Development aid: render each state to PNG files, then quit.
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > i + 1 {
            notch.snapshot(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
        }
        if CommandLine.arguments.contains("--swipe-test") {
            // Draws a circle and a triangle through the real overlay path and reports what was saved.
            swipe.arm()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
                print("overlay visible:", swipe.debugOverlayShown)
                let circle = (0..<60).map { i -> CGPoint in
                    let a = Double(i) / 60 * 2 * .pi
                    return CGPoint(x: 400 + 180 * cos(a), y: 300 + 120 * sin(a))
                }
                swipe.debugFinish(circle)
                print("after circle: shape =", UserDefaults.standard.string(forKey: SettingsKey.shape) ?? "-",
                      "crops =", UserDefaults.standard.string(forKey: SettingsKey.crops) ?? "-")
                let corners = [CGPoint(x: 100, y: 100), CGPoint(x: 400, y: 100), CGPoint(x: 250, y: 320)]
                var triangle: [CGPoint] = []
                for i in 0..<3 {
                    let from = corners[i], to = corners[(i + 1) % 3]
                    for step in 0..<20 {
                        let t = CGFloat(step) / 20
                        triangle.append(CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
                    }
                }
                swipe.debugFinish(triangle)
                print("after triangle: shape =", UserDefaults.standard.string(forKey: SettingsKey.shape) ?? "-",
                      "crops =", UserDefaults.standard.string(forKey: SettingsKey.crops) ?? "-")
                fflush(stdout)
                NSApp.terminate(nil)
            }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--settings-snapshot"), CommandLine.arguments.count > i + 1 {
            showSettings()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
                if let view = settingsWindow?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
                }
                NSApp.terminate(nil)
            }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--cloud-send"), CommandLine.arguments.count > i + 1 {
            // Sends one file the way a drop does, reports the outcome and quits.
            model.cloud.onDone = { print("sent", $0); exit(0) }
            model.cloud.onError = { print("error:", $0); exit(1) }
            model.cloud.send([URL(fileURLWithPath: CommandLine.arguments[i + 1])])
        }
        if let i = CommandLine.arguments.firstIndex(of: "--lock-preview"), CommandLine.arguments.count > i + 1 {
            notch.previewLockScreen(seconds: 6, render: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
        }
        #endif
    }

    private static var debugSettingsTab: Int {
        #if DEBUG
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--settings-tab"), args.count > i + 1 { return Int(args[i + 1]) ?? 0 }
        #endif
        return 0
    }

    @objc private func openNotch() { notch.openPinned() }
    @objc private func swipeShape() { swipe.arm() }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(
                rootView: SettingsView(store: model.store, showBrief: { [weak self] in self?.model.showBrief() },
                                       swipeShape: { [weak self] in self?.swipe.arm() },
                                       preview: { [weak self] on in self?.model.setPreview(on) },
                                       tab: Self.debugSettingsTab)))
            window.title = "Ledge Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
