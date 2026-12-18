import Foundation
import IOKit.ps

final class PowerMonitor: ObservableObject {
    @Published private(set) var level: Int?
    @Published private(set) var isPluggedIn = false
    @Published private(set) var justPluggedIn = false
    private var hasRead = false

    var symbol: String {
        if isPluggedIn { return "battery.100percent.bolt" }
        switch level ?? 100 {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    init() {
        read()
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue().read()
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    private func read() {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        guard let source = sources.first,
              let data = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
        else { return }
        level = data[kIOPSCurrentCapacityKey] as? Int
        let plugged = data[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        if plugged && !isPluggedIn && hasRead {
            justPluggedIn = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.justPluggedIn = false }
        }
        isPluggedIn = plugged
        hasRead = true
    }
}
