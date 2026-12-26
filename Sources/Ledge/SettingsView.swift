import SwiftUI
import ServiceManagement

struct SettingsView: View {
    let store: SectionStore
    var showBrief: () -> Void = {}
    var swipeShape: () -> Void = {}
    var preview: (NotchPreview?) -> Void = { _ in }
    @State var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings(showBrief: showBrief, swipeShape: swipeShape, preview: preview)
                .tabItem { Label("General", systemImage: "gearshape") }.tag(0)
            SectionSettings(store: store)
                .tabItem { Label("Sections", systemImage: "square.grid.2x2") }.tag(1)
            NextcloudSettings()
                .tabItem { Label("Nextcloud", systemImage: "cloud") }.tag(2)
        }
        .frame(width: 480, height: 720)
    }
}

private struct GeneralSettings: View {
    var showBrief: () -> Void = {}
    var swipeShape: () -> Void = {}
    @AppStorage(SettingsKey.swipeShape) private var swipeMode = false
    /// Holds the notch open or closed while a radius is being dragged, so the change can be seen.
    var preview: (NotchPreview?) -> Void = { _ in }
    @AppStorage(SettingsKey.closedCornerRadius) private var closedCornerRadius = Corner.closedStandard
    @AppStorage(SettingsKey.cornerRadius) private var cornerRadius = Corner.standard
    @AppStorage(SettingsKey.openOnHover) private var openOnHover = true
    @AppStorage(SettingsKey.hoverDelay) private var hoverDelay = 0.15
    @AppStorage(SettingsKey.liveActivity) private var liveActivity = true
    @AppStorage(SettingsKey.haptics) private var haptics = true
    @AppStorage(SettingsKey.detached) private var detached = false
    @AppStorage(SettingsKey.split) private var split = true
    @AppStorage(SettingsKey.levelPopups) private var levelPopups = true
    @AppStorage(SettingsKey.headphonePopups) private var headphonePopups = true
    @AppStorage(SettingsKey.transfers) private var transfers = true
    @AppStorage(SettingsKey.privacyDot) private var privacyDot = true
    @AppStorage(SettingsKey.showOpenVAMic) private var showOpenVAMic = false
    @AppStorage(SettingsKey.watchAlerts) private var watchAlerts = true
    @AppStorage(SettingsKey.heartLimit) private var heartLimit = 120
    @AppStorage(SettingsKey.morningBrief) private var morningBrief = true
    @AppStorage(SettingsKey.lockScreen) private var lockScreen = true
    @AppStorage(SettingsKey.shape) private var shapeName = ShapeKind.notch.rawValue
    @State private var previewEnd: DispatchWorkItem?
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Picker("Shape", selection: $shapeName) {
                ForEach(ShapeKind.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .onChange(of: shapeName) { _, _ in
                preview(.open)
                previewEnd?.cancel()
                let work = DispatchWorkItem { preview(nil) }
                previewEnd = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
            }
            if let kind = ShapeKind(rawValue: shapeName), kind != .notch {
                CropEditor(kind: kind, onEditing: { preview($0 ? .open : nil) }, swipe: swipeShape)
            }
            Toggle("Swipe-Shape mode: hold ⌥ and swipe a shape on screen", isOn: $swipeMode)
            Button("Draw a shape by swiping…", action: swipeShape)
            Toggle("Detached: float below the menu bar instead of a notch", isOn: $detached)
            Toggle("Split off a second bubble when two things are running", isOn: $split)
            Toggle("Volume and brightness popups", isOn: $levelPopups)
            Toggle("Headphone popup", isOn: $headphonePopups)
            Toggle("Download and file copy progress", isOn: $transfers)
            Toggle("Show when the camera or microphone is in use", isOn: $privacyDot)
            Toggle("Include OpenVA's always-on listening", isOn: $showOpenVAMic).disabled(!privacyDot)
            Toggle("Watch alerts: low battery, step goal, high heart rate", isOn: $watchAlerts)
            Stepper("Heart rate limit while still: \(heartLimit) bpm", value: $heartLimit, in: 90...180, step: 5)
                .disabled(!watchAlerts)
            Toggle("Morning brief on first wake", isOn: $morningBrief)
            Button("Show the brief now", action: showBrief)
            Toggle("Open when the pointer rests on the notch", isOn: $openOnHover)
            Slider(value: $hoverDelay, in: 0...0.8) { Text("Hover delay: \(hoverDelay, specifier: "%.2f") s") }
                .disabled(!openOnHover)
            Toggle("Show music, timers, OpenVA and charging beside the notch", isOn: $liveActivity)
            Slider(value: $cornerRadius, in: Corner.range) {
                Text("Open corner radius: \(Int(cornerRadius))")
            } onEditingChanged: { preview($0 ? .open : nil) }
            Slider(value: $closedCornerRadius, in: Corner.closedRange) {
                Text("Closed corner radius: \(Int(closedCornerRadius))")
            } onEditingChanged: { preview($0 ? .closed : nil) }
            if cornerRadius != Corner.standard || closedCornerRadius != Corner.closedStandard {
                Button("Reset corner radii") {
                    cornerRadius = Corner.standard
                    closedCornerRadius = Corner.closedStandard
                }
            }
            Toggle("Haptic feedback", isOn: $haptics)
            Toggle("Launch at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, enabled in
                    guard enabled != (SMAppService.mainApp.status == .enabled) else { return }
                    do {
                        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        loginError = nil
                    } catch {
                        loginError = error.localizedDescription
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            if let loginError { Text(loginError).foregroundStyle(.red).font(.caption) }
            Section {
                Toggle("Show on the lock screen", isOn: $lockScreen)
                ForEach(LockSection.allCases, id: \.self) { section in
                    LockSectionToggle(section: section).disabled(!lockScreen)
                }
            } header: {
                Text("Lock screen")
            } footer: {
                Text("Anyone at your Mac can see what you switch on here.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct LockSectionToggle: View {
    let section: LockSection
    @AppStorage private var isOn: Bool

    init(section: LockSection) {
        self.section = section
        _isOn = AppStorage(wrappedValue: section.enabledByDefault, section.key)
    }

    var body: some View { Toggle(section.title, isOn: $isOn) }
}
