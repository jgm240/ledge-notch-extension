import AppKit
import AudioToolbox
import CoreAudio

/// A short-lived popup about something that just changed.
enum Notice: Equatable {
    case volume(level: Double, muted: Bool)
    case brightness(level: Double)
    case headphones(name: String, battery: String?)
    case charging(level: Int)
    case done(name: String)
    case sensor(SensorUse)
    case alert(symbol: String, title: String, detail: String)
}

/// Watches volume, brightness and Bluetooth audio, and turns changes into notices.
final class SystemMonitor: ObservableObject {
    @Published private(set) var notice: Notice?

    private var timer: Timer?
    private var expiry: DispatchWorkItem?
    private var device: AudioObjectID = 0
    private var volume: (level: Float, muted: Bool)?
    private var brightness: Float?

    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    /// Private, but the only way to read the built-in display's brightness.
    private let getBrightness: GetBrightness? = {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_NOW), let symbol = dlsym(handle, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(symbol, to: GetBrightness.self)
    }()

    init() {
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.poll() }
        timer?.tolerance = 0.05
    }

    func show(_ notice: Notice, for seconds: Double = 1.6) {
        expiry?.cancel()
        self.notice = notice
        let work = DispatchWorkItem { [weak self] in self?.notice = nil }
        expiry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func poll() {
        pollAudio()
        pollBrightness()
    }

    private func pollAudio() {
        let current: AudioObjectID = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice,
                                          scope: kAudioObjectPropertyScopeGlobal) ?? 0
        if current != device {
            let first = device == 0
            device = current
            volume = nil            // another device has its own level; that isn't a change to report
            if !first { announceHeadphones(current) }
        }
        guard let level: Float32 = read(current, kAudioHardwareServiceDeviceProperty_VirtualMainVolume) else { return }
        let muted: UInt32 = read(current, kAudioDevicePropertyMute) ?? 0
        let new = (level: level, muted: muted != 0)
        defer { volume = new }
        guard let old = volume, abs(old.level - new.level) > 0.005 || old.muted != new.muted,
              UserDefaults.standard.bool(forKey: SettingsKey.levelPopups) else { return }
        show(.volume(level: Double(new.level), muted: new.muted))
    }

    private func pollBrightness() {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(8, &ids, &count)
        var value: Float = 0
        guard let display = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }),
              getBrightness?(display, &value) == 0 else { return }
        defer { brightness = value }
        guard let old = brightness, abs(old - value) > 0.015,
              UserDefaults.standard.bool(forKey: SettingsKey.levelPopups) else { return }
        show(.brightness(level: Double(value)))
    }

    private func announceHeadphones(_ device: AudioObjectID) {
        let transport: UInt32 = read(device, kAudioDevicePropertyTransportType, scope: kAudioObjectPropertyScopeGlobal) ?? 0
        guard transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE,
              UserDefaults.standard.bool(forKey: SettingsKey.headphonePopups),
              let unmanaged: Unmanaged<CFString> = read(device, kAudioObjectPropertyName, scope: kAudioObjectPropertyScopeGlobal)
        else { return }
        let name = unmanaged.takeRetainedValue() as String
        show(.headphones(name: name, battery: nil), for: 4)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let battery = Self.battery(of: name) else { return }
            DispatchQueue.main.async {
                guard let self, case .headphones(name, _) = self.notice else { return }
                self.show(.headphones(name: name, battery: battery), for: 3)
            }
        }
    }

    /// The charge macOS reports for a connected Bluetooth device, e.g. "80%" or "L 90% R 85%".
    private static func battery(of name: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let out = Pipe()
        process.standardOutput = out
        guard (try? process.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        for section in sections {
            for entry in section["device_connected"] as? [[String: Any]] ?? [] {
                guard let info = entry[name] as? [String: Any] else { continue }
                if let main = info["device_batteryLevelMain"] as? String { return main }
                let sides = [("L", "device_batteryLevelLeft"), ("R", "device_batteryLevelRight")]
                    .compactMap { side, key in (info[key] as? String).map { "\(side) \($0)" } }
                return sides.isEmpty ? nil : sides.joined(separator: " ")
            }
        }
        return nil
    }

    private func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                         scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        let pointer = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { pointer.deallocate() }
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, pointer) == noErr else { return nil }
        return pointer.move()
    }
}
