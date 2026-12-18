import AppKit
import CoreAudio
import CoreMediaIO

struct SensorUse: Equatable {
    var camera = false
    var microphone = false
    /// Known for the microphone only; macOS doesn't say which app holds the camera.
    var app: String?
    var active: Bool { camera || microphone }
}

/// Watches whether the camera or microphone is in use. Needs no permission of its own.
final class PrivacyMonitor: ObservableObject {
    @Published private(set) var use = SensorUse()
    var onStart: (SensorUse) -> Void = { _ in }
    private var timer: Timer?

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.poll() }
        timer?.tolerance = 0.3
    }

    private func poll() {
        var new = SensorUse()
        if UserDefaults.standard.bool(forKey: SettingsKey.privacyDot) {
            new.camera = Self.cameraRunning()
            if let app = Self.microphoneUser() {
                new.microphone = true
                new.app = app
            }
        }
        guard new != use else { return }
        let started = (new.camera && !use.camera) || (new.microphone && !use.microphone)
        use = new
        if started { onStart(new) }
    }

    private static func cameraRunning() -> Bool {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return false }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &devices) == noErr else { return false }
        return devices.contains { device in
            var running = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
            var value: UInt32 = 0
            var valueUsed: UInt32 = 0
            return CMIOObjectGetPropertyData(device, &running, 0, nil, 4, &valueUsed, &value) == noErr && value != 0
        }
    }

    private typealias ResponsiblePID = @convention(c) (pid_t) -> pid_t
    private static let responsiblePID: ResponsiblePID? = dlsym(UnsafeMutableRawPointer(bitPattern: -2),
        "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: ResponsiblePID.self) }

    /// The name of an app that is recording. System services don't count, and OpenVA only if asked for,
    /// since it listens for its wake word all the time.
    private static func microphoneUser() -> String? {
        guard #available(macOS 14.4, *) else { return nil }
        func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                       mElement: kAudioObjectPropertyElementMain)
        }
        var list = address(kAudioHardwarePropertyProcessObjectList)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr else { return nil }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &processes) == noErr else { return nil }

        let showOpenVA = UserDefaults.standard.bool(forKey: SettingsKey.showOpenVAMic)
        for process in processes {
            var running: UInt32 = 0, pid: pid_t = 0
            var four: UInt32 = 4
            var input = address(kAudioProcessPropertyIsRunningInput), owner = address(kAudioProcessPropertyPID)
            guard AudioObjectGetPropertyData(process, &input, 0, nil, &four, &running) == noErr, running != 0,
                  AudioObjectGetPropertyData(process, &owner, 0, nil, &four, &pid) == noErr else { continue }
            guard let app = NSRunningApplication(processIdentifier: responsiblePID?(pid) ?? pid),
                  let name = app.localizedName, app.bundleIdentifier != Bundle.main.bundleIdentifier,
                  showOpenVA || app.bundleIdentifier != "dev.openva.app" else { continue }
            return name
        }
        return nil
    }
}
