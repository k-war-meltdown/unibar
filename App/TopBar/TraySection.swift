import AppKit
import SwiftUI
import UniBarCore

/// UniBar's own controls, every app's icon, and the "more" button.
struct TraySection: View {
    let app: AppState
    let prefix: String
    let level: Int
    private var metrics: Metrics { app.settings.metrics }

    var body: some View {
        let counts = BarLayout.trayCounts(app)
        let shown = BarLayout.shownTray(app, counts.indices.contains(level) ? counts[level] : counts.last ?? 0)
        let folded = app.tray.visible.filter { icon in !shown.contains { $0.id == icon.id } }
        let all = app.tray.pills, pills = Self.pills(app), isPlaying = app.media.isPlaying
        HStack(spacing: 0) {
            ForEach(pills) { pill($0) }
            BarItem(id: "\(prefix)tray-more", label: "More icons", value: "\(folded.count + app.tray.hidden.count) hidden", hint: "More Icons",
                    width: metrics.trayButton, height: metrics.itemHeight,
                    actions: ItemActions(click: { anchor in
                        PopoverCenter.shared.toggle("tray-more", from: anchor, keyboard: true) { TrayMoreView(app: app, level: level, anchor: anchor) }
                    })) { Image(systemName: "chevron.up").font(.system(size: metrics.symbol - 2, weight: .medium)).foregroundStyle(.secondary) }
            ForEach(shown) { icon in
                let name = app.tray.name(icon), state = icon.isOn ? "on" : "off"
                BarItem(id: "\(prefix)tray-\(icon.id)", label: name, value: icon.hasState ? state : icon.text,
                        isActive: icon.isOn || app.tray.opener.openID == icon.id, hint: icon.hasState ? "\(name): \(state)" : name,
                        width: Self.width(icon, app), height: metrics.itemHeight,
                        actions: actions(icon, among: shown)) { TrayPicture(app: app, icon: icon) }
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            ControlButtons(app: app, prefix: prefix)
        }
        .animation(.bar, value: (pills + shown).map(\.id))
        .onChange(of: all, initial: true) { _, new in PillCamera.shared.show(new, isPlaying: isPlaying) }
        .onChange(of: isPlaying) { _, now in PillCamera.shared.show(all, isPlaying: now) }
    }

    /// macOS's own pills. They show as soon as their real picture is there.
    static func pills(_ app: AppState) -> [TrayIcon] { app.tray.pills.filter { PillCamera.shared.pictures[$0.id] != nil } }

    private func pill(_ icon: TrayIcon) -> some View {
        BarItem(id: "\(prefix)\(icon.id)", label: icon.label, value: icon.text, isActive: app.tray.opener.openID == icon.id, hint: icon.label,
                width: PillPicture.width(icon), height: metrics.itemHeight,
                actions: ItemActions(click: { app.tray.open(icon, from: $0) }, secondary: { anchor in
                    ItemMenu.live(icon, app, above: anchor)
                }, scroll: icon.pillOwner == LivePill.media ? { delta, anchor in
                    // The pill itself does not show the volume, so its name above the bar does.
                    app.sound.scroll(delta)
                    HoverLabel.shared.show("Volume: \(app.sound.text)", for: "\(prefix)\(icon.id)",
                                           at: NSPoint(x: anchor.frame.midX, y: anchor.barTop + HoverLabel.gap))
                } : nil, adjust: icon.pillOwner == LivePill.media ? { app.sound.step(up: $0) } : nil,
                hover: { inside, _ in app.tray.opener.pointer(on: icon, inside) })) { PillPicture(icon: icon) }
            .transition(.scale(scale: 0.8).combined(with: .opacity))
    }

    static func width(_ icon: TrayIcon, _ app: AppState) -> CGFloat {
        let m = app.settings.metrics
        if !icon.text.isEmpty { return Metrics.width(icon.text) + (app.settings.value.trayPictures ? MenusSection.space : m.trayIcon + 14) }
        return max(m.trayButton, (app.tray.pictures[icon.id]?.size.width ?? 0) + 14)
    }

    /// A right click does what it does in the menu bar of macOS. UniBar's own menu comes with the Option key, for macOS's own switches,
    /// and when the app does not answer.
    private func actions(_ icon: TrayIcon, among shown: [TrayIcon]) -> ItemActions {
        let id = "\(prefix)tray-\(icon.id)"
        return ItemActions(
            click: { app.tray.open(icon, from: $0) },
            secondary: { anchor in
                if icon.symbol != nil { ItemMenu.icon(icon, app, above: anchor) } else {
                    app.tray.openRightClickMenu(icon, from: anchor) { ItemMenu.icon(icon, app, above: anchor) }
                }
            },
            options: { ItemMenu.icon(icon, app, above: $0) },
            hover: { inside, _ in app.tray.opener.pointer(on: icon, inside) },
            dragged: { step in
                let ids = app.tray.visible.map(\.id)
                let new = step.phase == .ended ? BarDrag.shared.order(ids) { "\(prefix)tray-\($0)" } : ids
                BarDrag.shared.follow(id, step, in: shown.map { "\(prefix)tray-\($0.id)" })
                if new != ids { withAnimation(.bar) { app.tray.saveOrder(new + app.tray.hidden.map(\.id)) } }
            })
    }
}

/// The icon as macOS draws it. A text says enough by itself, and stays live and sharp. Without a picture the app's own icon stands in.
struct TrayPicture: View {
    let app: AppState
    let icon: TrayIcon
    var body: some View {
        let m = app.settings.metrics
        HStack(spacing: 4) {
            if let picture = app.tray.pictures[icon.id], icon.text.isEmpty { Self.shown(picture) } else if icon.text.isEmpty || !app.settings.value.trayPictures {
                if let image = app.tray.icon(icon) { IconView(image, size: m.trayIcon) } else {
                    Image(systemName: icon.symbol ?? "app.dashed").font(.system(size: m.symbol, weight: .medium))
                }
            }
            if !icon.text.isEmpty { Text(icon.text).font(Font(Metrics.digitFont)).lineLimit(1).fixedSize() }
        }
    }
    static func shown(_ picture: NSImage) -> some View { Image(nsImage: picture).renderingMode(picture.isTemplate ? .template : .original) }
}

/// The icons that do not stand in the bar.
struct TrayMoreView: View {
    let app: AppState
    let level: Int
    let anchor: Anchor
    @State private var query = ""
    @State private var selected: String?
    @FocusState private var focused: Bool

    /// Asked again when something changes, so that an icon that was brought into the bar leaves the list.
    private var icons: [TrayIcon] {
        let counts = BarLayout.trayCounts(app), shown = Set(BarLayout.shownTray(app, counts.indices.contains(level) ? counts[level] : counts.last ?? 0).map(\.id))
        return app.tray.visible.filter { !shown.contains($0.id) } + app.tray.hidden
    }

    var body: some View {
        let all = icons, term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = term.isEmpty ? all : all.filter { icon in
            [app.tray.name(icon), icon.label, icon.text].contains { $0.localizedStandardContains(term) }
        }
        let ids = matches.map(\.id)
        let current = selected.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
        PopoverPage(title: "More Icons") {
            if all.isEmpty { PopoverNote(app.permitted ? "Every icon is in the bar." : "UniBar needs its permission to find icons.") }
            if !all.isEmpty {
                SearchField(prompt: "Find an icon", text: $query, isFocused: $focused, move: {
                    selected = RowSelection.move(current, by: $0, in: ids)
                }, submit: {
                    if let icon = matches.first(where: { $0.id == current }) { open(icon) }
                }) { EmptyView() }.padding(.bottom, 6)
                if matches.isEmpty { PopoverNote("No matching icons") }
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(matches) { icon in
                                row(icon).background { RowShade(isChosen: focused && icon.id == current) }.id(icon.id)
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: CGFloat(min(matches.count, 10)) * Metrics.rowHeight)
                    .onChange(of: current) { if let current { reader.scrollTo(current) } }
                }
            }
            if app.canShowMenuBar {
                PopoverLine()
                PopoverRow("Show macOS Menu Bar", symbol: "menubar.rectangle") { app.showMenuBar() }
            }
        } end: {
            Text(matches.count, format: .number).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
        }
        .onAppear {
            focused = true
            PopoverCenter.shared.onEscape = { [text = $query] in
                guard !text.wrappedValue.isEmpty else { return false }
                text.wrappedValue = ""
                return true
            }
        }
        .onChange(of: query) { selected = nil }
    }

    private func open(_ icon: TrayIcon) {
        PopoverCenter.shared.close()
        app.tray.open(icon, from: anchor)
    }

    private func row(_ icon: TrayIcon) -> some View {
        PopoverRow(title: app.tray.name(icon), detail: icon.hasState ? icon.isOn ? "On" : "Off" : icon.text, endSpace: 24) {
            open(icon)
        } lead: {
            if let picture = app.tray.pictures[icon.id], picture.size.width <= Metrics.rowSymbol { TrayPicture.shown(picture) } else if let image = app.tray.icon(icon) {
                IconView(image, size: 18)
            } else { RowSymbol(icon.symbol ?? "app.dashed") }
        }
        .overlay(alignment: .trailing) {
            Button { withAnimation(.bar) { app.tray.bringForward(icon.id) } } label: {
                Image(systemName: "arrow.down.to.line").font(.callout.weight(.medium)).foregroundStyle(.secondary).frame(width: 28, height: 28)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain).help("Show in the bar").accessibilityLabel("Show \(app.tray.name(icon)) in the bar")
        }
    }
}
