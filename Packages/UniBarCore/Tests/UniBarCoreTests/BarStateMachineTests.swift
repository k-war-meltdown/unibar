import Testing
@testable import UniBarCore

struct BarStateMachineTests {
    func enhanced(permitted: Bool = true) -> BarStateMachine {
        var machine = BarStateMachine(permitted: permitted)
        _ = machine.handle(.choose(.enhanced))
        return machine
    }

    @Test func theJournalIsSavedBeforeAnythingChanges() {
        var machine = BarStateMachine(permitted: true)
        #expect(machine.handle(.choose(.enhanced)) == [.saveJournal, .apply(.enhanced), .startGuard])
        #expect(machine.handle(.choose(.enhanced)) == [])
    }
    @Test func withoutPermissionOnlyTheGuardIsMissing() {
        var machine = BarStateMachine(permitted: false)
        #expect(machine.handle(.choose(.enhanced)) == [.saveJournal, .apply(.enhanced), .askForPermission])
        #expect(machine.handle(.permission(true)) == [.startGuard])
        #expect(machine.handle(.permission(false)) == [.stopGuard])
    }
    @Test(arguments: [BarEvent.choose(.native), .emergency, .quit, .powerOff(opensAtLogin: false)])
    func everyWayOutRestores(event: BarEvent) {
        var machine = enhanced()
        #expect(machine.handle(event) == [.stopGuard, .restore])
        #expect(machine.mode == .native)
        #expect(machine.handle(event) == [])
    }
    @Test func shuttingDownKeepsTheSettingsWhenUniBarOpensAtLogin() {
        var machine = enhanced()
        #expect(machine.handle(.powerOff(opensAtLogin: true)) == [])
        #expect(machine.mode == .enhanced)
    }
    @Test func theGuardRestsWhileLockedOrWhenTheTopBarIsWanted() {
        var machine = enhanced()
        #expect(machine.handle(.session(active: false)) == [.stopGuard])
        #expect(machine.handle(.session(active: true)) == [.startGuard, .verify])
        #expect(machine.handle(.nativeBarWanted(true)) == [.stopGuard])
        #expect(machine.handle(.nativeBarWanted(false)) == [.startGuard])
    }
    @Test func nothingIsCheckedInNativeMode() {
        var machine = BarStateMachine(permitted: true)
        #expect(machine.handle(.settingsMayHaveChanged) == [])
        #expect(machine.handle(.session(active: true)) == [])
    }
    @Test func unifiedModeNeverStartsTheGuard() {
        var machine = BarStateMachine(permitted: true)
        #expect(machine.handle(.choose(.unified)) == [.saveJournal, .apply(.unified)])
        #expect(machine.guardRunning == false)
    }

    @Test func lostGuardStopsHidingAndCanBeReplaced() {
        var machine = enhanced()
        #expect(machine.handle(.guardStopped) == [.stopGuard])
        #expect(!machine.guardRunning)
        #expect(machine.handle(.guardStopped) == [])
        #expect(machine.handle(.settingsMayHaveChanged) == [.startGuard, .verify])
        #expect(machine.guardRunning)
    }

    @Test func rollbackPreservesPermissionChangesDuringAnAsyncSave() {
        var machine = enhanced()
        _ = machine.handle(.choose(.unified))
        _ = machine.handle(.permission(false))
        #expect(machine.handle(.journalFailed(previous: .enhanced)) == [])
        #expect(machine.mode == .enhanced)
        #expect(!machine.guardRunning)
        #expect(machine.handle(.permission(true)) == [.startGuard])
        #expect(machine.handle(.journalFailed(previous: .native)) == [.stopGuard])
    }
}
