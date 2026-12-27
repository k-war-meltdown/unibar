import Foundation
import UniBarCore

/// Reads and writes macOS settings in the same place the `defaults` command does.
struct MacSettings: SettingStore {
    func read(domain: String, key: String) -> SettingValue? {
        SettingValue(plist: CFPreferencesCopyValue(key as CFString, domain as CFString,
                                                   kCFPreferencesCurrentUser, kCFPreferencesAnyHost))
    }

    func write(domain: String, key: String, value: SettingValue) {
        CFPreferencesSetValue(key as CFString, value.plist, domain as CFString,
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
}

enum DockProcess {
    /// The Dock reads its delays only when it starts. macOS starts it again by itself.
    /// Call this only after a Dock setting really changed.
    static func restart() throws {
        let task = Process()
        task.executableURL = URL(filePath: "/usr/bin/killall")
        task.arguments = ["Dock"]
        try task.run()
        task.waitUntilExit()
    }
}

enum Restorer {
    /// Puts the saved originals back and says in plain words what happened.
    static func restoreNow(file: JournalFile = .standard) -> String {
        let journal: RecoveryJournal
        do {
            guard let saved = try file.load() else { return "Nothing to restore." }
            journal = saved
        } catch {
            journal = .lastResort
        }
        do {
            let changed = journal.restore(to: MacSettings())
            if changed { try DockProcess.restart() }
            let isBack = journal.settings.allSatisfy { saved in
                saved.original.means(saved.applied) || MacSettings().read(domain: saved.domain, key: saved.key)?.means(saved.applied) != true
            }
            guard isBack else { return "macOS did not accept the original values. They are still saved, so please try again." }
            try file.delete()
            return changed ? "Your original Dock settings are back." : "Your settings were already back."
        } catch {
            return "Could not finish restoring: \(error.localizedDescription)"
        }
    }
}
