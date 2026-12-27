import AppKit
import Observation
import UniBarCore

/// Carries out what `BarStateMachine` decides. Nothing else in UniBar may change macOS settings.
@MainActor @Observable final class NativeBarController {
    private(set) var machine = BarStateMachine(permitted: Permission.isGiven)
    private(set) var message: String?
    @ObservationIgnored private let file = JournalFile.standard
    @ObservationIgnored private let settings = MacSettings()
    @ObservationIgnored private var tap: PointerGuardTap?
    @ObservationIgnored private var restartedAt = Date.distantPast
    @ObservationIgnored private var lastApplied: BarMode?
    @ObservationIgnored private var wishes: Set<String> = []

    func send(_ event: BarEvent) {
        for effect in machine.handle(event) {
            if perform(effect) { continue }
            for undo in machine.handle(.emergency) { _ = perform(undo) }
            message = "UniBar could not save your settings, so it changed nothing."
            return
        }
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
        if machine.mode != .native { send(.choose(.native)) } else { message = Restorer.restoreNow(file: file) }
    }
    func restoreLeftovers() {
        if FileManager.default.fileExists(atPath: file.url.path) { restoreNow() }
    }

    /// Returns false only when the originals could not be saved or read. Then nothing may be changed.
    private func perform(_ effect: BarEffect) -> Bool {
        switch effect {
        case .saveJournal:
            do {
                try file.save(RecoveryJournal(changes: DockProfile.changes(for: machine.mode), store: settings,
                                              previous: file.load(), macOSBuild: Self.macOSBuild, now: .now))
            } catch { return false }
        case .apply:
            return applySaved()
        case .verify:
            tap?.update(Self.pointerRules)
            if settings.read(domain: DockProfile.domain, key: "autohide")?.means(.bool(false)) == true {
                message = "The Dock is showing because its auto-hide was turned off."   // the user's choice: do not undo it
                return true
            }
            return applySaved()
        case .startGuard:
            let tap = PointerGuardTap(rules: Self.pointerRules, cornerReached: { Task { @MainActor in TopBarHider.shared.pointerInCorner() } },
                                      topBarAsked: { Task { @MainActor in TopBarWatch.shared.edgeTouched() } })
            // Without the tap nobody could call the bar back, so it is hidden only together with it.
            if tap.start() { self.tap = tap; TopBarWatch.shared.start() } else { message = "Turn on UniBar under System & App Protection Override." }
        case .stopGuard:
            TopBarWatch.shared.stop()
            tap?.stop()
            tap = nil
        case .restore:
            message = Restorer.restoreNow(file: file)
        case .askForPermission:
            Permission.ask()
        }
        return true
    }

    private func applySaved() -> Bool {
        guard let journal = try? file.load() else { return false }
        if journal.apply(to: settings) {
            guard restartedAt.timeIntervalSinceNow < -60 || machine.mode != lastApplied else {
                message = "Something else keeps changing the Dock's settings, so UniBar stopped."
                return true
            }
            restartedAt = .now
            lastApplied = machine.mode
            try? DockProcess.restart()
        }
        return true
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
