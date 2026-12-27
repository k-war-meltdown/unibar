import Foundation
import IOKit.ps
import Observation

/// Called by macOS on the main thread when the battery or the charger changes.
private func powerChanged(_ info: UnsafeMutableRawPointer?) {
    guard let info else { return }
    let store = Unmanaged<PowerStore>.fromOpaque(info).takeUnretainedValue()
    MainActor.assumeIsolated { store.read() }
}

/// The battery, if this Mac has one.
@MainActor @Observable final class PowerStore {
    private(set) var hasBattery = false
    private(set) var percent = 0
    private(set) var isPluggedIn = false
    private(set) var isCharging = false
    private(set) var minutesLeft: Int?      // until empty, or until full while charging
    @ObservationIgnored private var source: CFRunLoopSource?

    func start() {
        guard source == nil else { return }
        source = IOPSNotificationCreateRunLoopSource(powerChanged, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        read()
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        source = nil
    }

    fileprivate func read() {
        guard let all = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(all)?.takeRetainedValue() as? [CFTypeRef] else { if hasBattery { hasBattery = false }; return }
        let batteries = list.compactMap { IOPSGetPowerSourceDescription(all, $0)?.takeUnretainedValue() as? [String: Any] }
        guard let battery = batteries.first(where: { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType }),
              battery[kIOPSIsPresentKey] as? Bool ?? true else { if hasBattery { hasBattery = false }; return }
        let now = battery[kIOPSCurrentCapacityKey] as? Int ?? 0, full = battery[kIOPSMaxCapacityKey] as? Int ?? 100
        percent = full > 0 ? min(100, now * 100 / full) : 0
        isPluggedIn = battery[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        isCharging = battery[kIOPSIsChargingKey] as? Bool ?? false
        let minutes = battery[isCharging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int ?? -1
        minutesLeft = minutes > 0 ? minutes : nil
        hasBattery = true
    }

    var symbol: String {
        if isCharging { return "battery.100percent.bolt" }
        return percent > 87 ? "battery.100percent" : percent > 62 ? "battery.75percent" : percent > 37 ? "battery.50percent"
            : percent > 12 ? "battery.25percent" : "battery.0percent"
    }

    var state: String {
        let time = minutesLeft.map { Duration.seconds($0 * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)) }
        if isCharging { return time.map { "Full in \($0)" } ?? "Charging" }
        if isPluggedIn { return "Plugged in, not charging" }
        return time.map { "\($0) left" } ?? "On battery"
    }
}
