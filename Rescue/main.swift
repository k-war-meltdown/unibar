import AppKit
import Carbon.HIToolbox
import UniBarCore

// UniBarRescue            keep running: restore if UniBar disappears, and listen for the emergency shortcut
// UniBarRescue --restore  restore now and stop
// UniBarRescue --status   show what is saved and stop
let arguments = CommandLine.arguments.dropFirst()
if arguments.contains("--restore") {
    print(Restorer.restoreNow())
    exit(0)
}
if arguments.contains("--status") {
    let journal = try? JournalFile.standard.load()
    print(journal.map { "Saved on \($0.savedAt.formatted()): \($0.settings.map(\.key).joined(separator: ", "))" } ?? "Nothing saved.")
    exit(0)
}
if let unknown = arguments.first {
    print("Unknown option \(unknown). Use --restore or --status.")
    exit(2)
}

@MainActor final class Watcher {
    private var observation: NSKeyValueObservation?
    private var pending: Task<Void, Never>?
    private var emergencyKey: HotKey?
    private var registered: KeyCombo?

    func start() {
        registerKey()
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("app.unibar.settings"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.registerKey() }
        }
        check(wait: 60)      // at login UniBar may need a moment to open
        observation = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            Task { @MainActor in self?.check(wait: 5) }
        }
    }

    /// The user can choose another shortcut in Settings. If macOS refuses it, the standard one is used.
    private func registerKey() {
        let standard = KeyCombo(keyCode: kVK_ANSI_B, modifiers: controlKey | optionKey | cmdKey)
        let combo = SettingsFile.standard.load().shortcuts["emergency"] ?? standard
        defer { tell() }
        if combo == registered { return }
        let key = emergencyKey ?? HotKey(id: 1) { [weak self] in self?.emergency() }
        emergencyKey = key
        if key.register(keyCode: combo.keyCode, modifiers: combo.modifiers) { registered = combo; return }
        NSLog("UniBarRescue: the chosen shortcut is taken")
        registered = key.register(keyCode: standard.keyCode, modifiers: standard.modifiers) ? standard : nil
    }

    /// UniBar shows these keys, so nobody learns some that do not work.
    private func tell() {
        guard let registered else { return }
        DistributedNotificationCenter.default().postNotificationName(Notification.Name(AppIdentity.emergencyKeys), object: nil,
            userInfo: ["keyCode": "\(registered.keyCode)", "modifiers": "\(registered.modifiers)"], deliverImmediately: true)
    }

    private var copies: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: AppIdentity.app).filter { $0 != .current && !$0.isTerminated }
    }
    private var isRunning: Bool { !copies.isEmpty }

    private func check(wait seconds: Int) {
        if isRunning {
            pending?.cancel()
            pending = nil
        } else if pending == nil {
            pending = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled, let self else { return }
                pending = nil
                if !isRunning { NSLog("UniBarRescue: %@", Restorer.restoreNow()) }
            }
        }
    }

    private func emergency() {
        for app in copies { app.forceTerminate() }
        NSLog("UniBarRescue: %@", Restorer.restoreNow())
        NSSound.beep()
    }
}

let watcher = Watcher()
NSApplication.shared.setActivationPolicy(.accessory)
watcher.start()
NSApplication.shared.run()
