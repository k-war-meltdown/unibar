public enum BarEvent: Equatable, Sendable {
    case choose(BarMode)
    case permission(Bool)          // System & App Protection Override given or taken away
    case session(active: Bool)     // screen locked, or another user switched in
    case settingsMayHaveChanged    // wake, display change, Dock restart
    case nativeBarWanted(Bool)     // "Show system top bar" pressed, and its end
    case guardStartFailed
    case guardStopped
    case journalFailed(previous: BarMode)
    case emergency
    case quit
    case powerOff(opensAtLogin: Bool)
}

public enum BarEffect: Equatable, Sendable {
    case saveJournal               // must finish before `apply`
    case apply(BarMode)
    case startGuard
    case stopGuard
    case verify                    // read the settings again and re-apply only what differs
    case restore                   // put the originals back, then delete the journal
    case askForPermission
}

/// Turns events into effects. It touches nothing itself, so every rule can be tested.
public struct BarStateMachine: Equatable, Sendable {
    public private(set) var mode: BarMode = .native
    public private(set) var guardRunning = false
    private var permitted: Bool
    private var active = true
    private var nativeWanted = false

    public init(permitted: Bool) { self.permitted = permitted }

    public mutating func handle(_ event: BarEvent) -> [BarEffect] {
        var effects: [BarEffect] = []
        switch event {
        case .choose(.native), .emergency, .quit:
            guard mode != .native else { return [] }
            mode = .native
            effects = setGuard() + [.restore]
        case .choose(let new):
            guard new != mode else { return setGuard() }
            mode = new
            effects = [.saveJournal, .apply(new)] + setGuard()
            if new == .enhanced && !permitted { effects.append(.askForPermission) }
        case .permission(let given):
            permitted = given
            effects = setGuard()
        case .session(let isActive):
            active = isActive
            effects = setGuard() + (isActive && mode != .native ? [.verify] : [])
        case .settingsMayHaveChanged:
            if mode != .native { effects = setGuard() + [.verify] }
        case .guardStartFailed:
            guardRunning = false
        case .guardStopped:
            if guardRunning { effects = [.stopGuard] }
            guardRunning = false
        case .journalFailed(let previous):
            // Roll back only the mode. Permission and session may have changed during the write.
            mode = previous
            effects = setGuard()
        case .nativeBarWanted(let wanted):
            nativeWanted = wanted
            effects = setGuard()
        case .powerOff(let opensAtLogin):
            guard mode != .native else { return [] }
            if opensAtLogin { return [] }   // UniBar is back after login; the journal stays on disk
            mode = .native
            effects = setGuard() + [.restore]
        }
        return effects
    }

    private mutating func setGuard() -> [BarEffect] {
        let wanted = mode == .enhanced && permitted && active && !nativeWanted
        guard wanted != guardRunning else { return [] }
        guardRunning = wanted
        return [wanted ? .startGuard : .stopGuard]
    }
}
