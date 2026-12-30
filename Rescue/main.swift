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
    private var shortcut: EmergencyShortcut?

    func start() {
        for name in ["app.unibar.settings", AppIdentity.emergencyKeys + ".request"] {
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] note in
                let request = note.userInfo?["request"] as? String
                MainActor.assumeIsolated { self?.registerKey(request: request) }
            }
        }
        registerKey()
        check(wait: 60)      // at login UniBar may need a moment to open
        observation = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            Task { @MainActor in self?.check(wait: 5) }
        }
    }

    /// The user can choose another shortcut in Settings. If macOS refuses it, the standard one is used.
    private func registerKey(request: String? = nil) {
        let standard = KeyCombo(keyCode: kVK_ANSI_B, modifiers: controlKey | optionKey | cmdKey)
        let settings = try? SettingsFile.standard.read()
        let combo = settings.map { $0.shortcuts["emergency"] ?? standard } ?? shortcut?.requested ?? standard
        let key = emergencyKey ?? HotKey(id: 1) { [weak self] in self?.emergency() }
        emergencyKey = key
        let result = EmergencyShortcut(requested: combo, standard: standard, previous: shortcut?.active) {
            key.register(keyCode: $0.keyCode, modifiers: $0.modifiers)
        }
        if result != shortcut, result.active == nil { NSLog("UniBarRescue: no emergency shortcut is available") }
        shortcut = result
        var message = result.message
        message["request"] = request
        message["pid"] = String(ProcessInfo.processInfo.processIdentifier)
        DistributedNotificationCenter.default().postNotificationName(Notification.Name(AppIdentity.emergencyKeys), object: nil,
                                                                      userInfo: message, deliverImmediately: true)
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
                if !isRunning {
                    await restoreIfStopped()
                }
            }
        }
    }

    private func restoreIfStopped() async {
        let result = await Task.detached {
            Restorer.restoreNow {
                NSRunningApplication.runningApplications(withBundleIdentifier: AppIdentity.app).allSatisfy(\.isTerminated)
            }
        }.value
        NSLog("UniBarRescue: %@", result)
    }

    private func emergency() {
        let targets = copies
        for app in targets { app.forceTerminate() }
        Task {
            // forceTerminate() returns before the process has necessarily stopped writing.
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            while targets.contains(where: { !$0.isTerminated }) && ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(50))
            }
            await restoreIfStopped()
            NSSound.beep()
        }
    }
}

let watcher = Watcher()
NSApplication.shared.setActivationPolicy(.accessory)
watcher.start()
NSApplication.shared.run()
