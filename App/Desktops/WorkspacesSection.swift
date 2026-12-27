import AppKit
import SwiftUI
import UniBarCore

/// Every desktop with the icons of its apps. An empty one is a dot. When space is short, all are dots, and then only the current number is left.
struct WorkspacesSection: View {
    let app: AppState
    let prefix: String
    let display: CGDirectDisplayID
    let level: Int
    let desktopApps: [Int: [DesktopApp]]
    @State private var pointed: Int?

    private static func apps(_ index: Int, _ app: AppState, _ display: CGDirectDisplayID, onlyDots: Bool) -> [DesktopApp] {
        onlyDots ? [] : app.desktops.space(index, on: display).flatMap { app.work.desktopApps[$0] } ?? []
    }

    /// The width of one mark with the space around it.
    private static func width(_ apps: [DesktopApp], isCurrent: Bool, _ m: Metrics) -> CGFloat {
        (apps.isEmpty ? m.desktopWidth(isCurrent: isCurrent) : m.desktopWidth(icons: apps.count)) + Metrics.desktopGap
    }

    static func width(_ app: AppState, display: CGDirectDisplayID, onlyDots: Bool) -> CGFloat {
        let current = app.desktops.current(on: display)
        return (0..<app.desktops.count(on: display)).reduce(0) { sum, index in
            sum + width(apps(index, app, display, onlyDots: onlyDots), isCurrent: index == current, app.settings.metrics)
        }
    }

    var body: some View {
        let count = app.desktops.count(on: display), current = app.desktops.current(on: display)
        HStack(spacing: 0) {
            if level > 1 { now(current) } else {
                ForEach(0..<count, id: \.self) { index in
                    let icons = app.desktops.space(index, on: display).flatMap { desktopApps[$0] } ?? []
                    mark(index, isCurrent: index == current, level > 0 ? [] : icons)
                }
            }
        }
        .animation(.bar, value: count)
        .animation(.bar, value: current)
        // Every click that failed counts, also when the reason is the same as before.
        .onChange(of: app.desktops.failures) {
            let first = prefix + (level > 1 ? "desktop-now" : "desktop-0")
            guard app.desktops.problem != nil, let anchor = ItemRegistry.shared.entries[first]?.anchor, anchor.screen == NSScreen.main else { return }
            PopoverCenter.shared.show("\(prefix)desktops", from: anchor) { DesktopList(app: app, display: display) }
        }
    }

    private func mark(_ index: Int, isCurrent: Bool, _ apps: [DesktopApp]) -> some View {
        let m = app.settings.metrics, name = "Desktop \(index + 1)"
        // The current desktop has nowhere to go, so its mark opens the list.
        var actions = actions(index) { anchor in
            HoverPreviews.shared.cancel()
            if isCurrent { openList(anchor) } else { app.desktops.go(to: index, on: display) }
        }
        let id = "\(prefix)desktop-\(index)", lists = app.settings.value.hoverShows == .previews && !Self.apps(index, app, display, onlyDots: false).isEmpty
        actions.hover = { inside, anchor in
            if inside { pointed = index; Task { await app.work.lookElsewhere() } } else if pointed == index { pointed = nil }
            guard lists else { if inside { HoverPreviews.shared.close() }; return }
            if inside {
                HoverPreviews.shared.enter(id, anchor, after: app.settings.value.hoverDelay) { AnyView(DesktopWindows(app: app, display: display, index: index)) }
            } else { HoverPreviews.shared.leave(anchor) }
        }
        let value = ((isCurrent ? ["Current"] : []) + apps.map(\.name)).joined(separator: ", ")
        return BarItem(id: id, label: name, value: value, isActive: isCurrent, hasShade: !apps.isEmpty, hint: lists ? "" : name,
                       width: Self.width(apps, isCurrent: isCurrent, m), height: m.itemHeight, actions: actions) {
            if apps.isEmpty {
                Capsule().fill(.primary.opacity(isCurrent ? 0.9 : pointed == index ? 0.6 : 0.28))
                    .frame(width: m.desktopWidth(isCurrent: isCurrent), height: m.desktopDot).animation(.hover, value: pointed)
            } else {
                HStack(spacing: 3) { ForEach(apps) { IconView(AppFaces.face($0.pid).icon, size: m.desktopIcon) } }
                    .opacity(isCurrent || pointed == index ? 1 : 0.6).animation(.hover, value: pointed)
            }
        }
    }

    private func now(_ number: Int?) -> some View {
        let m = app.settings.metrics, name = number.map { "Desktop \($0 + 1)" } ?? "Full-screen app"
        return BarItem(id: "\(prefix)desktop-now", label: name, value: "Current", hint: name, width: m.trayButton, height: m.itemHeight,
                       actions: actions(number) { openList($0) }) {
            if let number { Text("\(number + 1)").font(Font(Metrics.strongFont)).fixedSize() } else {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: m.symbol - 2, weight: .medium))
            }
        }
    }

    /// The menu also leads to the windows, for the keyboard, for VoiceOver, and when nothing shows under the pointer.
    private func actions(_ index: Int?, _ click: @escaping (Anchor) -> Void) -> ItemActions {
        ItemActions(click: click, secondary: { anchor in
            HoverPreviews.shared.cancel()
            var show: (@MainActor () -> Void)?
            if let index, !DesktopWindows.list(index, on: display, app).isEmpty { show = { showWindows(index, anchor) } }
            ItemMenu.desktops(app, above: anchor, showWindows: show) { openList(anchor) }
        },
                    scroll: { delta, _ in app.desktops.scroll(delta, on: display) })
    }

    private func showWindows(_ index: Int, _ anchor: Anchor) {
        PopoverCenter.shared.isByKeyboard = LastInput.isKey
        defer { PopoverCenter.shared.isByKeyboard = false }
        PopoverCenter.shared.show("\(prefix)desktop-windows", from: anchor, takesEscape: true) { DesktopWindows(app: app, display: display, index: index) }
    }

    private func openList(_ anchor: Anchor) {
        app.desktops.reload()
        app.desktops.checkShortcuts()
        PopoverCenter.shared.toggle("\(prefix)desktops", from: anchor) { DesktopList(app: app, display: display) }
    }
}

/// The windows of one desktop, above its dot. A click goes to the window, wherever it is.
struct DesktopWindows: View {
    let app: AppState
    let display: CGDirectDisplayID
    let index: Int

    static func list(_ index: Int, on display: CGDirectDisplayID, _ app: AppState) -> [OtherWindow] {
        guard let space = app.desktops.space(index, on: display) else { return [] }
        let windows = app.work.desktopWindows[space] ?? []
        return OtherWindows.rows(windows, recent: app.work.recent, shownFiles: [], limit: windows.count, groupUntitled: false)
    }

    var body: some View {
        let list = Self.list(index, on: display, app)
        PopoverPage(title: "Desktop \(index + 1)") {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(list) { window in
                        let detail = window.isMinimized ? "Minimized" : (window.title == window.app ? "" : window.app)
                        PopoverRow(title: window.title, detail: detail, action: { go(window) }) {
                            IconView(app.work.icon(of: window), size: 18)
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: CGFloat(min(list.count, 10)) * Metrics.rowHeight)
        }
        .onChange(of: list.isEmpty) { _, isEmpty in if isEmpty { HoverPreviews.shared.close() } }
    }

    private func go(_ window: OtherWindow) {
        PopoverCenter.shared.close()
        WindowTrip.go(to: window, app, onSelectedDesktop: true)
    }
}

/// Every desktop of one display with its number of windows.
struct DesktopList: View {
    let app: AppState
    let display: CGDirectDisplayID

    var body: some View {
        let current = app.desktops.current(on: display)
        PopoverPage(title: "Desktops", width: Metrics.narrow) {
            ForEach(0..<app.desktops.count(on: display), id: \.self) { index in
                PopoverRow("Desktop \(index + 1)", symbol: "macwindow", detail: detail(index), isSelected: index == current) {
                    PopoverCenter.shared.close()
                    app.desktops.go(to: index, on: display)
                }
            }
            PopoverLine()
            PopoverRow("Mission Control", symbol: "rectangle.3.group") { app.desktops.missionControl() }
            PopoverRow("Show Desktop", symbol: "menubar.dock.rectangle") { app.desktops.showDesktop() }
            if let problem = app.desktops.problem {
                PopoverLine()
                PopoverNote(problem, isProblem: true)
                PopoverButton("Open Keyboard Settings…") { SettingsPage.keyboard.open() }
            }
        }
        .task { await app.work.lookElsewhere() }
    }

    private func detail(_ index: Int) -> String {
        guard app.permitted else { return "Access required" }
        guard let space = app.desktops.space(index, on: display) else { return " " }
        let count = app.work.desktopWindows[space]?.count ?? 0
        return count == 0 ? "No windows" : count == 1 ? "1 window" : "\(count) windows"
    }
}
