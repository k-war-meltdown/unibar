import Foundation
import ServiceManagement

/// Installs the rescue helper. UniBar must not change any setting while `isReady` is false.
enum RescueAgent {
    private static var service: SMAppService { .agent(plistName: AppIdentity.rescuePlist) }
    static var isReady: Bool { service.status == .enabled }

    /// macOS remembers the helper as it was when it was registered, so a new version has to be registered again.
    static func install() async throws {
        let helper = Bundle.main.bundleURL.appending(path: "Contents/Helpers/UniBarRescue.app/Contents/MacOS/UniBarRescue")
        let changed = try? FileManager.default.attributesOfItem(atPath: helper.path)[.modificationDate] as? Date
        let version = "\(helper.path) \(changed?.timeIntervalSince1970 ?? 0)"
        let isCurrent = UserDefaults.standard.string(forKey: "rescueVersion") == version
        if isReady && isCurrent { return }
        if service.status != .notRegistered && !isCurrent { try? await service.unregister() }
        for attempt in 1...5 {
            do {
                try service.register()
                UserDefaults.standard.set(version, forKey: "rescueVersion")
                return
            } catch {
                if service.status == .requiresApproval || attempt == 5 { throw error }
                try? await Task.sleep(for: .seconds(1))      // macOS may still be removing the old one
            }
        }
    }
    static func remove() async throws { try await service.unregister() }
    static func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}
