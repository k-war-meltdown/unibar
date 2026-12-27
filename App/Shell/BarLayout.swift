import AppKit
import Observation
import UniBarCore

/// Decides how compact each section of one bar is. Widths come from the data, never from the screen.
@MainActor @Observable final class BarLayout {
    private(set) var levels: [SectionID: Int] = [:]
    private(set) var desktopApps: [Int: [DesktopApp]] = [:]
    @ObservationIgnored private let app: AppState
    @ObservationIgnored private let display: CGDirectDisplayID
    @ObservationIgnored private var current: Int?
    @ObservationIgnored private var isActive = true
    @ObservationIgnored var width: CGFloat = 0

    init(app: AppState, display: CGDirectDisplayID, width: CGFloat) {
        self.app = app
        self.display = display
        self.width = width
        update()
    }
    func stop() { isActive = false }

    /// Runs again by itself whenever something it read has changed.
    func update() {
        guard isActive else { return }
        generation += 1
        let mine = generation          // an older chain of updates ends here
        withObservationTracking { calculate() } onChange: { [weak self] in
            Task { @MainActor in if let self, self.generation == mine { self.update() } }
        }
    }

    private func calculate() {
        let settings = app.settings.value, locked = BarLock.shared.isLocked
        // Opening the launcher refreshes the window list. Hold its icon widths as well
        // as the folding levels so the refresh cannot push the Dock under the pointer.
        if PopoverCenter.shared.openID == "launcher", !levels.isEmpty { return }
        if desktopApps != app.work.desktopApps { desktopApps = app.work.desktopApps }
        if locked && !levels.isEmpty { return }
        let sections = Self.sections(app, display: display).map { SectionWidths(id: $0, widths: widths(of: $0)) }
        func count(_ id: SectionID) -> Int { sections.first { $0.id == id }?.widths.count ?? 1 }
        let steps = CompactStep.steps(trayLevels: count(.tray), windowLevels: count(.windows), menuLevels: count(.menus),
                                      keepsCommands: !app.menus.kept.isEmpty, custom: settings.compactOrder)
        let plan = SpacePlan(sections: sections, gap: app.settings.metrics.gap, steps: steps)
        // After the number of states changed, an old state number means nothing any more.
        let shape = plan.stops.count
        if shape != stopCount { current = nil; stopCount = shape }
        let next = plan.next(from: current, width: width - 16)
        current = next
        if plan.stops[next] != levels { levels = plan.stops[next] }
    }
    @ObservationIgnored private var stopCount = 0
    @ObservationIgnored private var generation = 0

    /// The parts of this bar in the user's order. One desktop needs no marks, and macOS's own Now Playing pill stands with the small icons.
    static func sections(_ app: AppState, display: CGDirectDisplayID) -> [SectionID] {
        let settings = app.settings.value
        return settings.sectionOrder.filter { id in
            !settings.hiddenSections.contains(id) && id != .media && (id != .workspaces || app.desktops.count(on: display) > 1)
        }
    }

    private func widths(of id: SectionID) -> [Double] {
        let m = app.settings.metrics
        switch id {
        case .launcher: return [m.appButton]
        case .menus:
            let items = app.menus.titles.enumerated().map { Double(MenusSection.width($1, $0, m)) }
            if items.isEmpty { return [Double(Metrics.width(app.menus.app?.localizedName ?? "", strong: true)) + MenusSection.space] }
            let kept = app.menus.kept.reduce(0) { $0 + Double(MenusSection.width(app.menus.name($1))) }
            let levels = SpacePlan.folding(items, keep: 2, more: Double(m.trayButton))
            return kept > 0 ? [levels[0] + kept] + levels : levels
        case .workspaces:
            return [false, true].map { Double(WorkspacesSection.width(app, display: display, onlyDots: $0)) } + [Double(m.trayButton)]
        case .windows: return WindowsSection.widths(app, display: display)
        case .media: return [0]         // macOS's own Now Playing pill stands with the small icons
        case .tray:
            let pills = TraySection.pills(app).reduce(0) { $0 + PillPicture.width($1) }
            let fixed = Double(ControlButtons.width(app) + m.trayButton + pills)
            return Self.trayCounts(app).map { shown in
                fixed + Self.shownTray(app, shown).reduce(0) { $0 + Double(TraySection.width($1, app)) }
            }
        case .clock:
            return [false, true].map { Double(ClockSection.width(app, compact: $0)) }
        }
    }

    /// How many icons each level shows.
    static func trayCounts(_ app: AppState) -> [Int] { WhatShows.trayCounts(total: app.tray.visible.count, most: app.settings.value.trayCount) }

    /// The first ones of the user's own order. The rest is under More Icons.
    static func shownTray(_ app: AppState, _ count: Int) -> [TrayIcon] {
        let all = app.tray.visible, keep = Set(IconPlaces.shown(all.map(\.id), count: count))
        return all.filter { keep.contains($0.id) }
    }
}
