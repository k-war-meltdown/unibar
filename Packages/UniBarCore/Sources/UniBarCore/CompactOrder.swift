extension CompactStep {
    /// Which section gives up space first. `custom` is the user's own order and may be empty.
    public static func steps(trayLevels: Int, windowLevels: Int, menuLevels: Int, keepsCommands: Bool = false, custom: [SectionID] = []) -> [CompactStep] {
        // The user's own commands are a shortcut to something that is in the menus anyway, so they go first.
        let kept: [CompactStep] = keepsCommands ? [.init(.menus, to: 1)] : []
        if !custom.isEmpty { return kept + custom.map { CompactStep($0, to: 99) } }
        return kept + [.init(.windows, to: 1), .init(.workspaces, to: 1), .init(.windows, to: 2), .init(.media, to: 1), .init(.tray, to: trayLevels - 2),
                       .init(.windows, to: 3), .init(.workspaces, to: 2), .init(.clock, to: 1), .init(.tray, to: trayLevels - 1),
                       .init(.windows, to: windowLevels - 1), .init(.menus, to: menuLevels - 1)]
    }
}
