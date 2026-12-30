import AppKit
import SwiftUI
import UniBarCore

/// One button of the apps and windows section: a single window, or an app with all its windows on this display.
struct WindowButton: Identifiable {
    let id: String
    let entry: AppEntry
    let windows: [WindowInfo]
    let isWindow: Bool
    /// What stands on the button, when there is room for a name.
    let name: String
    /// macOS tells badges, progress and attention for a whole app, so only its first button shows them.
    var speaksForApp = true
}

/// Decides which buttons there are, which ones fold away, and what they do.
@MainActor enum WindowButtons {
    /// Levels 0 to 2 are long titles, short titles and icons. From this level on windows are grouped, and then they fold.
    static let groupedLevel = 3
    static let fewest = 3

    /// Every button in the order of the bar. An app without windows here always gets one button.
    static func all(_ app: AppState, display: CGDirectDisplayID, grouped: Bool) -> [WindowButton] {
        let byApp = Dictionary(grouping: app.windows.windows(on: display), by: \.pid)
        // Open apps on the left, pinned apps that are closed after them, recent apps last.
        let entries = app.apps.entries, style = app.settings.value.titles
        let sorted = entries.filter { $0.pid != nil } + entries.filter { $0.pid == nil && !$0.isRecent } + entries.filter { $0.pid == nil && $0.isRecent }
        return sorted.flatMap { entry -> [WindowButton] in
            let here = entry.pid.flatMap { byApp[$0] } ?? []
            if grouped || here.isEmpty { return [WindowButton(id: "app-\(entry.id)", entry: entry, windows: here, isWindow: false, name: entry.name)] }
            return here.map { window in
                WindowButton(id: "window-\(window.id)", entry: entry, windows: [window], isWindow: true,
                             name: WindowName.button(style, app: entry.name, title: window.title, windows: here.count), speaksForApp: window.id == here[0].id)
            }
        }
    }

    /// 0 open, 1 pinned but closed, 2 recent. Some space stands between the groups.
    static func cluster(_ button: WindowButton) -> Int { button.entry.pid != nil ? 0 : button.entry.isRecent ? 2 : 1 }
    static func gaps(_ buttons: [WindowButton]) -> Double {
        Double(max(0, Set(buttons.map(cluster)).count - 1)) * Double(Metrics.groupGap)
    }

    static func isGrouped(_ app: AppState, level: Int) -> Bool {
        switch app.settings.value.windowButtons {
        case .off: false
        case .on: true
        case .whenShort: level >= groupedLevel
        }
    }

    /// The same steps as `SpacePlan.folding`: the first fold takes two buttons, because "more" needs a place.
    static func shownCount(_ total: Int, level: Int) -> Int {
        let folds = level - groupedLevel
        return folds <= 0 || total - 2 < fewest ? total : max(fewest, total - 1 - folds)
    }

    /// What the user chose for this kind of button. Open apps always show.
    static func choice(_ button: WindowButton, _ app: AppState) -> BarPlace {
        switch cluster(button) {
        case 0: .show
        case 1: app.settings.value.closedApps
        default: app.settings.value.recentApps
        }
    }

    /// The buttons that stand in the bar now, and the ones behind the three dots.
    static func parts(_ app: AppState, display: CGDirectDisplayID, grouped: Bool) -> (bar: [WindowButton], dots: [WindowButton]) {
        let every = all(app, display: display, grouped: grouped).filter { choice($0, app) != .hide }
        let bar = every.filter { WhatShows.isInBar(choice($0, app), unfolded: app.showsAllApps) }
        return (bar, bar.count == every.count ? [] : every.filter { !WhatShows.isInBar(choice($0, app), unfolded: app.showsAllApps) })
    }

    /// True while the three dots have been opened and there is something to fold away again.
    static func canFold(_ app: AppState, _ bar: [WindowButton]) -> Bool { app.showsAllApps && bar.contains { choice($0, app) == .fold } }

    /// Recent apps fold first, then the apps that were used longest ago. The front app comes last.
    static func split(_ app: AppState, display: CGDirectDisplayID, level: Int) -> (shown: [WindowButton], folded: [WindowButton]) {
        let (buttons, closed) = parts(app, display: display, grouped: isGrouped(app, level: level))
        let count = shownCount(buttons.count, level: level)
        guard count < buttons.count else { return (buttons, closed) }
        let place = Dictionary(app.windows.recent.enumerated().map { ($0.element, $0.offset) }) { first, _ in first }
        let ranks = buttons.enumerated().map { offset, button -> (Int, Int, Int, Int) in
            let windows = button.isWindow ? button.windows : button.entry.pid.map { app.windows.windows(of: $0) } ?? []
            return (button.entry.isRecent ? 1 : 0, button.entry.id == app.apps.frontID ? 0 : 1,
                    windows.compactMap { place[$0.id] }.min() ?? .max, offset)
        }
        let kept = Set(buttons.indices.sorted { ranks[$0] < ranks[$1] }.prefix(count))
        return (buttons.indices.filter { kept.contains($0) }.map { buttons[$0] }, buttons.indices.filter { !kept.contains($0) }.map { buttons[$0] } + closed)
    }

    static func showsTitle(_ button: WindowButton, level: Int, _ app: AppState) -> Bool {
        button.isWindow && level < 2 && app.settings.value.titles != .none
    }

    static func width(_ button: WindowButton, level: Int, _ app: AppState) -> CGFloat {
        let metrics = app.settings.metrics
        guard showsTitle(button, level: level, app) else { return metrics.appButton }
        // As wide as its text, up to the limit, so short titles leave no hole in the bar.
        // The name of the app in front is stronger. Everyone gets the room for that, so nothing moves when another app comes forward.
        let natural = metrics.appIcon + Metrics.width(button.name, strong: true) + AppFace.space + 2 * metrics.appShade.inset
        return max(metrics.appButton, min(natural, level == 0 ? metrics.windowWide : metrics.windowShort))
    }

    /// The buttons that can change places with this one: pinned apps of the same group. Open and closed apps stand in two groups.
    static func neighbors(of button: WindowButton, _ shown: [WindowButton]) -> [WindowButton] {
        shown.filter { cluster($0) == cluster(button) && $0.entry.isPinned && $0.entry.id != AppStore.finder }
    }

    /// Follows the drag. On letting go the app stands where the gap was. An open app that was not pinned is kept there, as in the Dock.
    static func drag(_ button: WindowButton, _ step: ItemDrag, _ app: AppState, _ shown: [WindowButton], prefix: String) {
        HoverPreviews.shared.cancel()
        let row = neighbors(of: button, shown), entry = button.entry
        if step.phase == .ended {
            var pins = app.apps.pinned
            if !pins.contains(entry.id) { pins.append(entry.id) }
            // An app with several windows counts where its first one stands.
            let name = { (id: String) in id == entry.id ? prefix + button.id : row.first { $0.entry.id == id }.map { prefix + $0.id } ?? "" }
            let new = BarDrag.shared.order(pins, name: name)
            BarDrag.shared.follow(prefix + button.id, step, in: [])
            if new != app.apps.pinned { withAnimation(.bar) { app.apps.pinned = new } }
        } else {
            BarDrag.shared.follow(prefix + button.id, step, in: row.filter { $0.entry.id != entry.id }.map { prefix + $0.id })
        }
    }

    // MARK: What a click does

    private static func current(_ button: WindowButton, _ app: AppState) -> WindowInfo? {
        let id = button.windows.first?.id
        return button.isWindow ? app.windows.windows.first { $0.id == id } : nil
    }

    static func click(_ button: WindowButton, _ app: AppState, prefix: String, from anchor: Anchor) {
        HoverPreviews.shared.cancel()
        let entry = button.entry
        app.badges.seen(entry.id)
        if let window = current(button, app) {
            if window.id == app.windows.activeID && !window.isMinimized { app.windows.minimize(window) } else { app.windows.focus(window) }
            return
        }
        let windows = entry.pid.map { app.windows.windows(of: $0) } ?? []
        let open = windows.filter { !$0.isMinimized }
        switch AppClick.action(isRunning: entry.pid != nil, isFront: app.apps.frontID == entry.id, openWindows: open.count,
                               minimizedWindows: windows.count - open.count) {
        case .launch, .reopen: app.apps.open(entry)
        case .activate: app.apps.activate(entry)
        case .minimize: if let window = open.first { app.windows.minimize(window) }
        case .showWindows: showWindows(of: entry, app, prefix: prefix, from: anchor)
        }
    }

    static func secondary(_ button: WindowButton, _ app: AppState, prefix: String, from anchor: Anchor) {
        HoverPreviews.shared.cancel()
        let showAll: @MainActor () -> Void = { showWindows(of: button.entry, app, prefix: prefix, from: anchor) }
        MenuPresenter.pop(AppMenu.make(for: button.entry, window: current(button, app), app: app, showAll: showAll), above: anchor)
    }

    static func showWindows(of entry: AppEntry, _ app: AppState, prefix: String, from anchor: Anchor) {
        guard let pid = entry.pid else { app.apps.open(entry); return }
        let ids = app.windows.windows(of: pid).map(\.id)
        guard !ids.isEmpty else { app.apps.open(entry); return }
        PopoverCenter.shared.toggle("\(prefix)windows-\(entry.id)", from: anchor) {
            PreviewView(app: app, title: entry.name, ids: ids, owner: pid, available: anchor.screen?.frame.width ?? 800)
        }
    }

    // MARK: Dropping files

    /// Apps are pinned and folders are added. Returns false when there was neither.
    static func keep(_ urls: [URL], _ app: AppState) -> Bool {
        urls.map { app.apps.pin(appAt: $0) || app.apps.addFolder($0) }.contains(true)
    }

    static func drop(_ urls: [URL], on button: WindowButton, _ app: AppState) -> Bool {
        guard !urls.isEmpty else { return false }
        if urls.allSatisfy({ $0.pathExtension == "app" }) { return keep(urls, app) }
        app.apps.open(urls, with: button.entry)
        return true
    }

    static func bringForward(_ button: WindowButton, _ app: AppState) {
        if let window = current(button, app) { app.windows.focus(window) } else if button.entry.pid != nil { app.apps.activate(button.entry) }
    }

    /// Apps and folders are the only files the bar keeps.
    static func canKeep(_ urls: [URL]) -> Bool {
        urls.contains { $0.pathExtension == "app" || (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
    }
}

/// Apps and windows, then the user's folders and the Trash.
struct WindowsSection: View {
    let app: AppState
    let prefix: String
    let display: CGDirectDisplayID
    let level: Int
    /// The width of the buttons, and of the whole place they stand in.
    @State private var used = CGFloat(0)
    @State private var room = CGFloat(0)

    /// The width of every level. It never grows from one level to the next.
    static func widths(_ app: AppState, display: CGDirectDisplayID) -> [Double] {
        let s = app.settings.value, icon = Double(app.settings.metrics.appButton)
        let (single, dots) = WindowButtons.parts(app, display: display, grouped: s.windowButtons == .on)
        let last = s.windowButtons == .whenShort ? WindowButtons.parts(app, display: display, grouped: true).bar : single
        let gaps = WindowButtons.gaps(single)
        let extras = (s.showFolders ? s.folders.count : 0) + (s.showTrash ? 1 : 0) + (!dots.isEmpty || WindowButtons.canFold(app, single) ? 1 : 0)
        let fixed = Double(Metrics.groupGap) + icon * Double(extras)
        let open = (0..<WindowButtons.groupedLevel).map { level in
            single.reduce(gaps) { $0 + Double(WindowButtons.width($1, level: level, app)) }
        }
        let compact = SpacePlan.folding(Array(repeating: icon, count: last.count), keep: WindowButtons.fewest, more: icon).map { $0 + gaps }
        return (open + compact).map { $0 + fixed }
    }

    var body: some View {
        let (shown, folded) = WindowButtons.split(app, display: display, level: level)
        let s = app.settings.value, canFold = WindowButtons.canFold(app, shown + folded)
        let lens = lensRow(shown, folded, canFold), isGhost = DockLens.shared.drawing == prefix, rowHasNames = hasNames(shown)
        let effect = HoverRule.effect(s.hoverEffect, isOpen: false, rowHasNames: rowHasNames)
        HStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { cluster in
                let group = shown.filter { WindowButtons.cluster($0) == cluster }
                if !group.isEmpty, shown.contains(where: { WindowButtons.cluster($0) < cluster }) { Color.clear.frame(width: Metrics.groupGap, height: 1) }
                ForEach(group) { button($0, among: shown, isGhost, rowHasNames).transition(Self.comingAndGoing) }
            }
            if !folded.isEmpty { MoreAppsButton(app: app, prefix: prefix, folded: folded, isGhost: isGhost) }
            if canFold { FewerAppsButton(app: app, prefix: prefix, isGhost: isGhost) }
            KeepPlace(app: app)
            if s.showFolders { ForEach(s.folders, id: \.self) { FolderButton(app: app, prefix: prefix, path: $0, isGhost: isGhost, effect: effect) } }
            if s.showTrash { TrashButton(app: app, prefix: prefix, isGhost: isGhost, effect: effect) }
        }
        .animation(.bar, value: shown.map(\.id))
        .onChange(of: s.runningAppHover) { _, mode in
            if mode != .previews { HoverPreviews.shared.close() }
        }
        .onChange(of: app.windows.activeID) { _, id in
            if s.previews, let window = app.windows.windows.first(where: { $0.id == id }), window.display == display { PreviewCache.shared.remember(window) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { used = $0 }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
        .onChange(of: lens, initial: true) { _, new in DockLens.shared.update(new, on: prefix) }
        .onDisappear { DockLens.shared.update(nil, on: prefix) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Apps and windows")
    }

    private func hasNames(_ shown: [WindowButton]) -> Bool { shown.contains { WindowButtons.showsTitle($0, level: level, app) } }

    /// What the lens needs to draw this row.
    private func lensRow(_ shown: [WindowButton], _ folded: [WindowButton], _ canFold: Bool) -> LensRow {
        let s = app.settings.value, m = app.settings.metrics
        var items = shown.map { AppButton.lensItem($0, app, prefix, level: level) }
        if !folded.isEmpty { items.append(MoreAppsButton.lensItem(prefix, app, folded)) }
        if canFold { items.append(FewerAppsButton.lensItem(prefix, m)) }
        if s.showFolders { items += s.folders.map { FolderButton.lensItem($0, prefix, m, app.apps.iconChanges) } }
        if s.showTrash { items.append(TrashButton.lensItem(prefix, app)) }
        return LensRow(items: items, effect: HoverRule.effect(s.hoverEffect, isOpen: false, rowHasNames: hasNames(shown)), showsLabels: s.hoverShows != .nothing,
                       strength: s.hoverStrength, smoothness: s.hoverSmoothness, metrics: m, room: max(0, (room - used) / 2))
    }

    /// New buttons grow in their place once the others have made room. Old ones go at once, so nothing lies on top of each other.
    private static let comingAndGoing = AnyTransition.asymmetric(
        insertion: .scale(scale: 0.6).combined(with: .opacity).animation(.smooth(duration: 0.2).delay(0.1)), removal: .identity)

    private func button(_ button: WindowButton, among shown: [WindowButton], _ isGhost: Bool, _ rowHasNames: Bool) -> some View {
        AppButton(app: app, prefix: prefix, button: button, shown: shown, level: level, isGhost: isGhost, rowHasNames: rowHasNames)
    }
}

/// The button of one app or one window.
struct AppButton: View {
    let app: AppState
    let prefix: String
    let button: WindowButton
    /// Every button that shows now, for dragging.
    let shown: [WindowButton]
    let level: Int
    let isGhost: Bool
    let rowHasNames: Bool
    @State private var isHovered = false

    private var entry: AppEntry { button.entry }
    private var window: WindowInfo? { button.isWindow ? button.windows.first : nil }
    private var windowTitle: String { Self.title(button) }

    private static func title(_ button: WindowButton) -> String {
        guard button.isWindow, let window = button.windows.first, !window.title.isEmpty else { return button.entry.name }
        return window.title
    }

    private static func isActive(_ button: WindowButton, _ app: AppState) -> Bool {
        button.isWindow ? button.windows.first?.id == app.windows.activeID : button.entry.id == app.apps.frontID
    }

    private static func showsDot(_ button: WindowButton, _ app: AppState, level: Int) -> Bool {
        button.entry.pid != nil && BarStyle.marksOpen(hasName: WindowButtons.showsTitle(button, level: level, app))
    }

    /// Everything on the button. The bar and the lens show the same.
    private static func face(_ button: WindowButton, _ app: AppState, level: Int, isRaised: Bool = false, inLens: Bool = false) -> AppFace {
        let entry = button.entry, metrics = app.settings.metrics, showsTitle = WindowButtons.showsTitle(button, level: level, app)
        return AppFace(icon: app.apps.icon(entry), size: metrics.appIcon, badgeSize: metrics.badge,
                       title: showsTitle ? button.name : nil,
                       tabs: app.windows.browserTabs.total(button.windows),
                       count: button.isWindow ? 0 : button.windows.count, badge: button.speaksForApp ? app.badges.badges[entry.id] : nil,
                       progress: button.speaksForApp ? app.badges.progress[entry.id] : nil,
                       sign: sign(button, app), isFront: isActive(button, app), side: metrics.appShade.inset,
                       isDimmed: entry.isAway || !button.windows.isEmpty && button.windows.allSatisfy(\.isMinimized),
                       isLaunching: !inLens && app.apps.launching.contains(entry.id), raise: isRaised ? app.settings.value.hoverStrength : nil)
    }

    private static func sign(_ button: WindowButton, _ app: AppState) -> AppSign? {
        // The first button of an app also speaks for windows that have no button here, such as those on another desktop.
        let own = Set(button.windows.map { Int($0.id) }), news = app.news.desk.items.filter { $0.app == button.entry.id }
        guard !news.isEmpty else { return nil }
        let shown = Set((button.windows.first.map { app.windows.windows(on: $0.display) } ?? []).map { Int($0.id) })
        return news.filter { news in
            news.window.map { own.contains($0) || !button.isWindow || button.speaksForApp && !shown.contains($0) } ?? button.speaksForApp
        }.map(\.sign).min()
    }

    static func lensItem(_ button: WindowButton, _ app: AppState, _ prefix: String, level: Int) -> LensItem {
        let face = face(button, app, level: level, inLens: true)
        let label = button.entry.pid != nil && app.settings.value.runningAppHover == .nothing ? nil : title(button)
        return LensItem(id: prefix + button.id, label: label, look: face.look, isActive: isActive(button, app), showsDot: showsDot(button, app, level: level),
                        isLaunching: app.apps.launching.contains(button.entry.id), grows: button.entry.pid == nil, face: AnyView(face))
    }

    var body: some View {
        let metrics = app.settings.metrics
        // The lens makes icons grow. Everything else happens here.
        let effect = HoverRule.effect(app.settings.value.hoverEffect, isOpen: entry.pid != nil, rowHasNames: rowHasNames)
        let isRaised = isHovered && effect == .lift
        BarItem(id: prefix + button.id, label: windowTitle == entry.name ? entry.name : "\(windowTitle), \(entry.name)",
                value: value(button.speaksForApp ? app.badges.badges[entry.id] : nil),
                isActive: Self.isActive(button, app), showsDot: Self.showsDot(button, app, level: level), isGhost: isGhost,
                marksHover: effect == .highlight, isTall: true,
                width: WindowButtons.width(button, level: level, app), height: metrics.itemHeight, actions: actions) {
            Self.face(button, app, level: level, isRaised: isRaised)
        }
    }

    private func value(_ badge: String?) -> String {
        var parts: [String] = []
        if let tabs = app.windows.browserTabs.total(button.windows) { parts.append(BrowserTabs.label(tabs)) }
        if let badge { parts.append(Int(badge) == nil ? badge : "\(badge) unread") }
        if let sign = Self.sign(button, app), sign != .unread { parts.append(NewsText.spoken(sign)) }
        if button.speaksForApp, let progress = app.badges.progress[entry.id] { parts.append("\(Int(min(max(progress, 0), 1) * 100)) percent done") }
        if let window { if window.isMinimized { parts.append("minimized") } } else if !button.windows.isEmpty {
            parts.append(button.windows.count == 1 ? "1 window" : "\(button.windows.count) windows")
        }
        if entry.pid == nil { parts.append(entry.isAway ? "its disk is not connected" : "not open") }
        return parts.joined(separator: ", ")
    }

    private var actions: ItemActions {
        let app = app, button = button, entry = entry, prefix = prefix
        var actions = ItemActions(
            click: { WindowButtons.click(button, app, prefix: prefix, from: $0) },
            secondary: { WindowButtons.secondary(button, app, prefix: prefix, from: $0) },
            hover: { inside, anchor in
                isHovered = inside
                guard app.settings.value.runningAppHover == .previews, !windowIDs.isEmpty else {
                    if inside { HoverPreviews.shared.close() }
                    return
                }
                if inside { HoverPreviews.shared.enter(prefix + button.id, anchor, after: app.settings.value.hoverDelay) { preview } } else {
                    HoverPreviews.shared.leave(anchor)
                }
            },
            drop: { WindowButtons.drop($0, on: button, app) },
            dropHover: { WindowButtons.bringForward(button, app) })
        if entry.id != AppStore.finder, entry.isPinned || entry.pid != nil {
            actions.dragged = { WindowButtons.drag(button, $0, app, shown, prefix: prefix) }
        }
        if entry.isPinned, entry.id != AppStore.finder {
            actions.draggedOut = {
                let isOpen = entry.pid != nil, place = ItemRegistry.shared.entries[prefix + button.id]?.anchor
                app.apps.unpin(entry.id)
                guard let place else { return }
                UndoNote.show(isOpen ? "\(entry.name) stays only while it is open" : "\(entry.name) was removed", from: place) { app.apps.undoUnpin() }
            }
        }
        return actions
    }

    private var windowIDs: [CGWindowID] { window.map { [$0.id] } ?? entry.pid.map { app.windows.windows(of: $0).map(\.id) } ?? [] }
    private var preview: AnyView { AnyView(PreviewView(app: app, title: entry.name, ids: windowIDs, isHover: true)) }
}

/// What an app button shows: the icon, and only what is needed on top of it.
struct AppFace: View {
    let icon: NSImage
    let size: CGFloat
    let badgeSize: (text: CGFloat, height: CGFloat)
    let title: String?
    let tabs: Int?
    let count: Int
    let badge: String?
    let progress: Double?
    let sign: AppSign?
    let isFront: Bool
    /// From the edge of the button to the shape behind it.
    let side: CGFloat
    let isDimmed: Bool
    let isLaunching: Bool
    /// How strongly the icon is lifted under the pointer. Nil while it rests.
    let raise: Double?
    @State private var isPulsing = false
    @State private var isUp = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Before the icon, between icon and name, and after the name.
    private static let paddings: (CGFloat, CGFloat, CGFloat) = (7, 7, 11)
    static let space = paddings.0 + paddings.1 + paddings.2
    private var wantsAttention: Bool { sign == .asks }

    /// The same text means the same picture.
    var look: String {
        let done = progress.map { Int($0 * 100) } ?? -1
        return "\(ObjectIdentifier(icon).hashValue) \(size) \(tabs ?? 0) \(count) \(badge ?? "") \(done) \(sign?.rawValue ?? -1) \(isDimmed) \(isFront && title != nil)"
    }

    var body: some View {
        HStack(spacing: Self.paddings.1) {
            picture
            if let title {
                Text(title).font(Font(isFront ? Metrics.strongFont : Metrics.font)).lineLimit(1).truncationMode(.tail)
                    .opacity(isFront ? 1 : isDimmed ? 0.45 : BarStyle.quiet)
            }
        }
        .frame(maxWidth: title == nil ? nil : .infinity, alignment: .leading)
        .padding(.leading, title == nil ? 0 : Self.paddings.0 + side).padding(.trailing, title == nil ? 0 : Self.paddings.2 + side)
        .task(id: wantsAttention) { await pulse() }
        .onChange(of: isLaunching, initial: true) { _, starts in
            guard starts, !reduceMotion else { withAnimation(.press) { isUp = false }; return }
            withAnimation(.easeOut(duration: 0.32).repeatForever(autoreverses: true)) { isUp = true }
        }
    }

    private var picture: some View {
        IconView(icon, size: size)
            .opacity(isDimmed ? 0.45 : 1)
            .overlay(alignment: .bottom) { if let progress { bar(min(max(progress, 0), 1)) } }
            .overlay(alignment: .bottomTrailing) {
                if count > 1 {
                    // The thin line keeps its shape visible on a dark bar.
                    label("\(count)", .white, Color(white: 0.25)).overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1)).offset(x: 4, y: 2)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let badge, !badge.isEmpty {
                    label(badge, .white, .red).offset(x: corner, y: -corner)
                } else if let tabs {
                    tabBadge(tabs).offset(x: corner, y: -corner)
                }
            }
            .overlay(alignment: .topLeading) {
                if let sign, sign != .unread {
                    SignMark(sign: sign, size: badgeSize).offset(x: -corner, y: -corner)
                } else if let tabs, let badge, !badge.isEmpty {
                    tabBadge(tabs).offset(x: -corner, y: -corner)
                }
            }
            .scaleEffect(isPulsing ? 1.12 : 1 + (raise ?? 0) * 0.16, anchor: .bottom)
            .offset(y: isUp ? -6 : raise == nil ? 0 : -2)
            .opacity(isLaunching && reduceMotion ? 0.6 : 1)
            .animation(.bar, value: raise)
    }

    /// How far a mark stands out over the corner of the icon.
    private var corner: CGFloat { (size * 0.2).rounded() }
    private func tabBadge(_ tabs: Int) -> some View {
        label(BrowserTabs.badge(tabs), .white, Color(white: 0.22))
            .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1))
            .allowsHitTesting(false)
    }

    private func label(_ text: String, _ color: Color, _ fill: Color) -> some View { BadgeLabel(text: text, color: color, fill: fill, size: badgeSize) }

    private func bar(_ value: Double) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Color.black.opacity(0.5))
            Capsule().fill(Color.accentColor).frame(width: size * value)
        }
        .frame(width: size, height: 4)
    }

    /// Three gentle pulses. The dot stays until the user opens the app.
    private func pulse() async {
        guard wantsAttention, !reduceMotion else { isPulsing = false; return }
        for _ in 0..<3 {
            for isBig in [true, false] {
                withAnimation(.easeInOut(duration: 0.35)) { isPulsing = isBig }
                try? await Task.sleep(for: .milliseconds(350))
                if Task.isCancelled { isPulsing = false; return }
            }
        }
    }
}

/// What an app has to say, at the upper left corner of its icon. An unread number speaks for itself.
struct SignMark: View {
    let sign: AppSign
    let size: (text: CGFloat, height: CGFloat)
    var body: some View {
        switch sign {
        case .asks: BadgeLabel(text: "!", color: .black, fill: .orange, size: size).accessibilityHidden(true)
        case .finished: symbol("checkmark")
        case .ended, .changed: symbol("bell.fill")
        case .unread: EmptyView()
        }
    }
    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: size.text - 2, weight: .bold)).foregroundStyle(.white)
            .frame(width: size.height, height: size.height).background(Circle().fill(Color.accentColor)).accessibilityHidden(true)
    }
}

/// The words for what an app has to say.
enum NewsText {
    static func row(_ sign: AppSign, badge: String?) -> String {
        switch sign {
        case .asks: "Wants an answer"
        case .finished: "Finished"
        case .ended: "Progress ended"
        case .changed: "Changed"
        case .unread: badge.map { Int($0) == nil ? "New" : "\($0) unread" } ?? "New"
        }
    }
    static func spoken(_ sign: AppSign) -> String { sign == .asks ? "wants attention" : row(sign, badge: nil).lowercased() }
}

/// A number or a mark at the corner of an icon.
struct BadgeLabel: View {
    let text: String
    let color: Color
    let fill: Color
    let size: (text: CGFloat, height: CGFloat)
    var body: some View {
        Text(text).font(.system(size: size.text, weight: .bold)).monospacedDigit().foregroundStyle(color).lineLimit(1)
            .padding(.horizontal, size.height * 0.27).frame(minWidth: size.height, minHeight: size.height).background(Capsule().fill(fill)).fixedSize()
    }
}
