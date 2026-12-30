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
    }

    func synchronize(domain: String) throws {
        guard CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}

enum DockProcess {
    private struct RestartFailed: LocalizedError {
        let status: Int32
        var errorDescription: String? { "The Dock did not restart (status \(status)). Your settings are still saved. Please try again." }
    }

    /// The Dock reads its delays only when it starts. macOS starts it again by itself.
    /// Call this only after a Dock setting really changed, on the recovery worker.
    static func restart() throws {
        let task = Process()
        task.executableURL = URL(filePath: "/usr/bin/killall")
        task.arguments = ["Dock"]
        try run(task, timeout: .seconds(3))
    }

    static func run(_ task: Process, timeout: DispatchTimeInterval) throws {
        let finished = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in finished.signal() }
        try task.run()
        guard finished.wait(timeout: .now() + timeout) == .success else {
            if task.isRunning { task.terminate() }
            if finished.wait(timeout: .now() + .milliseconds(250)) == .timedOut, task.isRunning {
                kill(task.processIdentifier, SIGKILL)
            }
            throw POSIXError(.ETIMEDOUT)
        }
        guard task.terminationReason == .exit, task.terminationStatus == 0 else {
            throw RestartFailed(status: task.terminationStatus)
        }
    }
}

enum Restorer {
    /// Puts the saved originals back and says in plain words what happened.
    static func restoreNow(file: JournalFile = .standard, ifNeeded: () -> Bool = { true }) -> String {
        do {
            return try file.withLock {
                guard ifNeeded() else { return "UniBar reopened." }
                return try restoreLocked(file: file)
            }
        } catch { return "Could not finish restoring: \(error.localizedDescription)" }
    }

    static func restoreLocked(file: JournalFile) throws -> String {
        let settings = MacSettings()
        guard let recovery = try file.loadForRestore() else { return "Nothing to restore." }
        try settings.synchronize(domain: DockProfile.domain)
        let result = try file.update(recovery.journal, action: .restore, store: settings, restart: DockProcess.restart)
        switch result {
        case .incomplete, .throttled: return "macOS did not accept the original values. They are still saved, so please try again."
        case .restarted, .unchanged:
            if recovery.usedFallback { return "The saved file was damaged. UniBar cleared matching Dock overrides. Check auto-hide in System Settings." }
            return result == .restarted ? "Your original Dock settings are back." : "Your settings were already back."
        }
    }
}
