import AppKit
import SwiftUI
import UniBarCore

/// Option-Tab: hold Option and press Tab to walk through the windows, let go to switch. Windows on other desktops come after the ones here.
@MainActor @Observable final class WindowSwitcher {
    fileprivate(set) var items: [WindowInfo] = []
    fileprivate(set) var others: [OtherWindow] = []
    fileprivate(set) var selected = 0
    @ObservationIgnored private let app: AppState
    @ObservationIgnored private var held: NSEvent.ModifierFlags = []
    @ObservationIgnored private var session: Task<Void, Never>?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var isShown = false
    /// Where the pointer was. A pointer that only rests there chooses nothing.
    @ObservationIgnored private var pointer = NSPoint.zero
    private static let popoverID = "switcher"

    init(app: AppState) { self.app = app }

    /// The shortcut was pressed: the first time it starts, after that it moves on.
    func trigger() {
        if session != nil {
            step(NSEvent.modifierFlags.contains(.shift) && !held.contains(.shift) ? -1 : 1)
            if !isShown { show() }
            return
        }
        guard let screen else { return }
        items = ordered
        others = elsewhere()
        guard !items.isEmpty || !others.isEmpty else { return }
        selected = grid(screen).start(isFirstActive: items.first?.id == app.windows.activeID)
        held = NSEvent.modifierFlags.intersection([.option, .command, .control])
        if held.isEmpty { finish(); return }        // a very quick tap: the key is already up again
        refresh = Task { [weak self] in await self?.lookAgain() }
        session = Task { [weak self] in
            var checks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self else { return }
                checks += 1
                if isShown && PopoverCenter.shared.openID != Self.popoverID { end(); return }     // closed with a click outside
                if !NSEvent.modifierFlags.isSuperset(of: held) { finish(); return }
                if checks == 4 && !isShown { show() }
            }
        }
    }

    /// Most recently used first. Minimized windows come last, or a quick tap would bring back what was just put away.
    private var ordered: [WindowInfo] {
        let place = Dictionary(app.windows.recent.enumerated().map { ($0.element, $0.offset) }) { first, _ in first }
        return app.windows.windows.sorted { a, b in
            if a.isMinimized != b.isMinimized { return !a.isMinimized }
            return (place[a.id] ?? .max, a.id) < (place[b.id] ?? .max, b.id)
        }
    }

    fileprivate func grid(_ screen: NSScreen) -> SwitchGrid { SwitchGrid(here: items.count, others: others.count, columns: SwitcherView.columns(screen)) }

    private func elsewhere() -> [OtherWindow] {
        let local = Set(items.map { Int($0.id) })
        let far = app.work.others.filter { !local.contains($0.id) }
        return OtherWindows.rows(far, recent: app.work.recent, shownFiles: [], limit: far.count, groupUntitled: false)
    }

    /// Windows elsewhere can have come or gone since the last switch of desktops. The windows here keep their places meanwhile.
    private func lookAgain() async {
        await app.work.lookElsewhere()
        guard !Task.isCancelled, session != nil else { return }
        let chosen = selected >= items.count && others.indices.contains(selected - items.count) ? others[selected - items.count].id : nil, new = elsewhere()
        guard new != others else { return }
        others = new
        if items.isEmpty && others.isEmpty { end(); return }
        if let chosen { selected = others.firstIndex { $0.id == chosen }.map { $0 + items.count } ?? max(0, items.count - 1) }
    }

    /// The display with the active window, otherwise the one with the pointer.
    private var screen: NSScreen? {
        let active = app.windows.windows.first { $0.id == app.windows.activeID }
        return NSScreen.screens.first { active != nil && PanelController.id(of: $0) == active?.display }
            ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    }

    private func step(_ by: Int) {
        let count = items.count + others.count
        guard count > 0 else { return }
        selected = (selected + by + count) % count
    }

    private func show() {
        guard let screen else { return }
        PopoverCenter.shared.showCentered(Self.popoverID, on: screen) { SwitcherView(app: app, switcher: self, screen: screen) }
        isShown = true
        pointer = NSEvent.mouseLocation
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            guard let self, session != nil else { return event }
            if event.type == .flagsChanged {
                if !event.modifierFlags.isSuperset(of: held) { finish() }
                return event
            }
            switch event.keyCode {
            case 48: step(event.modifierFlags.contains(.shift) ? -1 : 1)       // Tab
            case 123: step(-1)                                                  // arrow keys
            case 124: step(1)
            case 125: selected = grid(screen).move(selected, by: 1)
            case 126: selected = grid(screen).move(selected, by: -1)
            case 36, 76: finish()                                               // Return and Enter
            case 53: end()                                                      // Escape
            default: break
            }
            return nil
        }
    }

    fileprivate func point(at index: Int) {
        let now = NSEvent.mouseLocation
        guard now != pointer else { return }
        pointer = now
        if selected != index { selected = index }
    }

    fileprivate func choose(_ index: Int) {
        selected = index
        finish()
    }

    private func finish() {
        let choice = items.indices.contains(selected) ? items[selected].id : nil
        let mayLeave = isShown || SwitchGrid(here: items.count, others: others.count, columns: 1).mayTap(selected)
        let far = mayLeave && others.indices.contains(selected - items.count) ? others[selected - items.count] : nil
        end()
        if let window = app.windows.windows.first(where: { $0.id == choice }) { app.windows.focus(window) } else if let far { WindowTrip.go(to: far, app) }
    }

    #if DEBUG
    /// Shows an example, for drawings.
    func pretend() { (items, others, selected) = (ordered, OtherWindows.rows(app.work.others, recent: [], shownFiles: [], limit: 7), 1) }
    #endif

    private func end() {
        refresh?.cancel()
        refresh = nil
        session?.cancel()
        session = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if isShown && PopoverCenter.shared.openID == Self.popoverID { PopoverCenter.shared.close() }
        isShown = false
    }
}

/// The switcher's panel: every window as a card, in rows.
struct SwitcherView: View {
    let app: AppState
    let switcher: WindowSwitcher
    let screen: NSScreen
    private static let card: CGFloat = 190

    static func columns(_ screen: NSScreen) -> Int { min(max(Int((screen.frame.width - 160) / (card + 8)), 1), 7) }

    var body: some View {
        let grid = switcher.grid(screen)
        let count = grid.here + grid.others
        let columns = grid.rows.map(\.count).max() ?? 1
        let both = grid.here > 0 && grid.others > 0
        let width = CGFloat(columns) * (Self.card + 8) - 8 + (grid.isOneRow && both ? 16 : 0)
        let ideal = CGFloat(grid.rows.count) * 154 + (grid.others > 0 ? (both && !grid.isOneRow ? 80 : 36) : 0)
        VStack(spacing: 6) {
            HStack {
                Text("Windows").font(.headline)
                Spacer()
                Text("\(switcher.selected + 1) of \(count)").monospacedDigit().foregroundStyle(.secondary)
            }.padding(.horizontal, Metrics.rowSide).frame(height: 26)
            ScrollViewReader { reader in
                ScrollView { cards(grid) }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: min(ideal, screen.frame.height - 128))
                    .onChange(of: grid.rows.first { $0.contains(switcher.selected) }?.first, initial: true) { _, row in
                        if let row { reader.scrollTo(row) }
                    }
            }
        }
        .frame(width: width)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Window switcher")
    }

    @ViewBuilder private func cards(_ grid: SwitchGrid) -> some View {
        if grid.isOneRow, grid.here > 0, grid.others > 0 {
            HStack(alignment: .top, spacing: 24) {
                group("Here", [Array(0..<grid.here)])
                group("Other Desktops", [Array(grid.here..<grid.here + grid.others)])
            }
        } else {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(grid.rows, id: \.self) { row in
                    VStack(alignment: .leading, spacing: 8) {
                        if row.first == 0 && grid.here > 0 && grid.others > 0 { PopoverHeading("Here") }
                        if row.first == grid.here { PopoverHeading("Other Desktops") }
                        HStack(spacing: 8) { ForEach(row, id: \.self) { card($0) } }
                    }.id(row.first ?? 0)
                }
            }
        }
    }

    /// A group without cards does not show, and the only group needs no name.
    @ViewBuilder private func group(_ title: String?, _ rows: [[Int]]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if let title { PopoverHeading(title) }
                ForEach(rows, id: \.self) { row in HStack(spacing: 8) { ForEach(row, id: \.self) { card($0).id($0) } } }
            }
        }
    }

    @ViewBuilder private func card(_ i: Int) -> some View {
        let here = switcher.items, far = switcher.others, showsPictures = app.settings.value.previews && PreviewCache.isAllowed
        if here.indices.contains(i) {
            WindowCard(window: here[i], width: Self.card, isChosen: i == switcher.selected, showsPicture: showsPictures,
                       select: { switcher.choose(i) }, pointed: { switcher.point(at: i) })
        } else if far.indices.contains(i - here.count) {
            FarCard(window: far[i - here.count], icon: app.work.icon(of: far[i - here.count]), width: Self.card, isChosen: i == switcher.selected,
                    select: { switcher.choose(i) }, pointed: { switcher.point(at: i) })
        }
    }
}
