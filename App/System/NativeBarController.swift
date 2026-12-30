import AppKit
import Observation
import UniBarCore

/// Carries out what `BarStateMachine` decides. Nothing else in UniBar may change macOS settings.
@MainActor @Observable final class NativeBarController {
    private(set) var machine = BarStateMachine(permitted: Permission.isGiven)
    private var dockMessage: String?
    private var guardFailed = false
    var message: String? { dockMessage ?? (guardFailed ? "Turn on UniBar under System & App Protection Override." : nil) }
    @ObservationIgnored private var tap: PointerGuardTap?
    @ObservationIgnored private var restartRetry: Task<Void, Never>?
    @ObservationIgnored private var wishes: Set<String> = []
    @ObservationIgnored private let worker = DockWorker()
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var verifying: Int?
    @ObservationIgnored private var quitting = false
    @ObservationIgnored private(set) var removing = false

    func send(_ event: BarEvent) {
        guard !quitting, !removing else { return }
        let effects = machine.handle(event)
        for effect in effects {
            switch effect {
            case .saveJournal:
                // The worker saves and applies under one lock so Rescue cannot intervene.
                beginChange()
            case .apply(let mode): enqueue(.apply(mode, Self.macOSBuild))
            case .verify:
                tap?.update(Self.pointerRules)
                if verifying != revision { enqueue(.verify) }
            case .restore:
                beginChange()
                enqueue(.restore)
            case .startGuard: startGuard()
            case .stopGuard: stopGuard()
            case .askForPermission: Permission.ask()
            }
        }
    }

    private func beginChange() {
        revision += 1
        verifying = nil
        restartRetry?.cancel()
        restartRetry = nil
        guardFailed = false
        dockMessage = nil
    }

    /// Keep Dock transactions ordered and drop obsolete requests before taking the file lock.
    private func enqueue(_ request: DockWorker.Request, retry: Bool = true) {
        if case .verify = request { verifying = revision }
        pending = Task { [pending, revision] in
            await pending?.value
            guard self.revision == revision else { return }
            let result = await worker.perform(request)
            guard self.revision == revision else { return }
            if case .verify = request { verifying = nil }
            if let previous = result.rollback {
                beginChange()
                send(.journalFailed(previous: previous))
                if AppState.shared.settings.value.mode != previous { AppState.shared.settings.value.mode = previous }
            }
            dockMessage = result.message
            if retry && result.retry && !quitting && restartRetry == nil { scheduleRetry() }
        }
    }

    private func scheduleRetry() {
        restartRetry = Task { [weak self, revision] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self, self.revision == revision, !quitting else { return }
            restartRetry = nil
            if verifying == nil { enqueue(.verify, retry: false) }
        }
    }

    func drain() async { await pending?.value }

    /// Freeze mode selection before removal's first suspension, including late startup callbacks.
    func beginRemoval() -> Bool {
        guard !quitting, !removing else { return false }
        restoreNow()
        removing = true
        return true
    }

    func cancelRemoval() {
        removing = false
        send(.permission(Permission.isGiven))
    }

    func finish(shuttingDown: Bool) async {
        if !shuttingDown { send(.quit) }
        quitting = true
        restartRetry?.cancel()
        stopGuard()
        await drain()
    }

    /// Several parts may want the real top bar at the same time. It stays reachable until none of them does.
    func wantTopBar(_ wanted: Bool, for reason: String) {
        let before = wishes.isEmpty
        if wanted { wishes.insert(reason) } else { wishes.remove(reason) }
        if wishes.isEmpty != before { send(.nativeBarWanted(!wishes.isEmpty)) }
    }

    /// Someone uses the real top bar now, so nothing may hide it.
    var isTopBarWanted: Bool { !wishes.isEmpty }

    /// Restores whatever is still saved, also when UniBar believes that nothing is hidden.
    func restoreNow() {
        guard !quitting, !removing else { return }
        if machine.mode != .native { send(.choose(.native)) } else { beginChange(); enqueue(.restore) }
    }
    func restoreLeftovers() {
        if FileManager.default.fileExists(atPath: JournalFile.standard.url.path) { restoreNow() }
    }

    private func startGuard() {
        let tap = PointerGuardTap(rules: Self.pointerRules, cornerReached: { [weak self] sender in
            Task { @MainActor in if self?.tap === sender { TopBarHider.shared.pointerInCorner() } }
        }, topBarAsked: { [weak self] sender in
            Task { @MainActor in if self?.tap === sender { TopBarWatch.shared.edgeTouched() } }
        }, stopped: { [weak self] sender in
            Task { @MainActor in
                guard let self, self.tap === sender else { return }
                self.guardFailed = true
                self.send(.guardStopped)
                TopBarHider.shared.show()
            }
        })
        // Without the tap nobody could call the bar back, so it is hidden only together with it.
        guardFailed = !tap.start()
        if guardFailed {
            _ = machine.handle(.guardStartFailed)
        } else {
            self.tap = tap
            TopBarWatch.shared.start()
        }
    }

    private func stopGuard() {
        guard let tap else { return }
        TopBarWatch.shared.stop()
        tap.stop()
        self.tap = nil
    }

    static var pointerRules: PointerGuard {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        CGGetActiveDisplayList(UInt32(ids.count), &ids, &count)
        func corner(_ name: String) -> Bool {      // 0 and 1 both mean "no action"
            CFPreferencesGetAppIntegerValue("wvous-\(name)-corner" as CFString, DockProfile.domain as CFString, nil) > 1
        }
        return PointerGuard(displays: ids.prefix(Int(count)).map(CGDisplayBounds), leftCornerOpen: corner("tl"), rightCornerOpen: corner("tr"),
                            bottomLeftOpen: corner("bl"), bottomRightOpen: corner("br"))
    }

    static var macOSBuild: String {
        (NSDictionary(contentsOfFile: "/System/Library/CoreServices/SystemVersion.plist")?["ProductBuildVersion"] as? String) ?? "unknown"
    }
}

/// Synchronous file locks, preference flushes and the bounded restart process run off the main actor.
private actor DockWorker {
    enum Request: Sendable { case apply(BarMode, String), verify, restore }
    struct Outcome: Sendable {
        var message: String?
        var rollback: BarMode?
        var retry = false
    }
    private let file = JournalFile.standard
    private let settings = MacSettings()
    private var restartedAt: ContinuousClock.Instant?
    private var committed = BarMode.native

    func perform(_ request: Request) -> Outcome {
        do { return try file.withLock { try transaction(request) } }
        catch {
            if case .restore = request { return Outcome(message: "Could not finish restoring: \(error.localizedDescription)") }
            return Outcome(message: "Could not save your Dock settings: \(error.localizedDescription)", rollback: committed)
        }
    }

    private func transaction(_ request: Request) throws -> Outcome {
        if case .restore = request {
            committed = .native
            return Outcome(message: try Restorer.restoreLocked(file: file))
        }
        let recovery = try file.loadForRestore()
        if recovery?.usedFallback == true {
            committed = .native
            return Outcome(message: try Restorer.restoreLocked(file: file), rollback: .native)
        }
        let previous = recovery?.journal
        try settings.synchronize(domain: DockProfile.domain)
        let journal: RecoveryJournal, action: JournalFile.Action
        switch request {
        case .apply(let mode, let build):
            journal = RecoveryJournal(changes: DockProfile.changes(for: mode), store: settings, previous: previous, macOSBuild: build, now: .now)
            try file.save(journal)
            committed = mode
            // A prior mode's successful restart must not suppress a retry for this change.
            restartedAt = nil
            action = .apply
        case .verify:
            guard let previous else {
                committed = .native
                return Outcome(message: "The saved Dock settings are missing. UniBar stopped changing the Dock.", rollback: .native)
            }
            if settings.read(domain: DockProfile.domain, key: "autohide")?.means(.bool(false)) == true {
                return Outcome(message: "The Dock is showing because its auto-hide was turned off.")
            }
            journal = previous
            action = .verify(throttled: restartedAt.map { $0.duration(to: .now) < .seconds(60) } ?? false)
        case .restore: preconditionFailure("Restoration already handled")
        }
        do {
            let result = try file.update(journal, action: action, store: settings) {
                try DockProcess.restart()
                restartedAt = .now
            }
            switch result {
            case .throttled: return Outcome(message: "UniBar paused automatic Dock changes after a recent restart.")
            case .incomplete: return Outcome(message: "macOS did not accept all the Dock settings. Your originals are still saved.")
            case .unchanged, .restarted: return Outcome()
            }
        } catch {
            return Outcome(message: "Could not finish changing the Dock settings: \(error.localizedDescription)", retry: true)
        }
    }
}
