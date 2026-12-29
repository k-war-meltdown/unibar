import AppKit
import SwiftUI
import UniBarCore

/// Holds the apps that do not show. As long as they can unfold into the bar, its arrow points there. The dots mean a menu.
struct MoreAppsButton: View {
    let app: AppState
    let prefix: String
    let folded: [WindowButton]
    let isGhost: Bool

    @State private var pendingHover: Task<Void, Never>?

    private static func unfolds(_ folded: [WindowButton], _ app: AppState) -> Bool {
        !app.showsAllApps && folded.contains { WindowButtons.choice($0, app) == .fold }
    }
    private static func label(_ folded: [WindowButton], _ app: AppState) -> String {
        unfolds(folded, app) ? "Show \(folded.count) More \(folded.count == 1 ? "App" : "Apps")" : "More Apps"
    }
    /// An app that has something to say is marked here too, in the same way as on its icon.
    private static func sign(_ folded: [WindowButton], _ app: AppState) -> AppSign? {
        let ids = Set(folded.map(\.entry.id))
        return app.news.desk.items.filter { ids.contains($0.app) }.map(\.sign).min()
    }

    @ViewBuilder private static func face(_ folded: [WindowButton], _ app: AppState) -> some View {
        let metrics = app.settings.metrics
        Image(systemName: unfolds(folded, app) ? "chevron.right" : "ellipsis").font(.system(size: metrics.appSymbol - 2, weight: .medium)).foregroundStyle(.secondary)
            .frame(width: metrics.appIcon, height: metrics.appIcon)
            .overlay(alignment: .topLeading) {
                if let sign = sign(folded, app) { SignMark(sign: sign, size: metrics.badge).offset(x: -5, y: -5) }
            }
    }
    static func lensItem(_ prefix: String, _ app: AppState, _ folded: [WindowButton]) -> LensItem {
        LensItem(id: "\(prefix)apps-more", label: label(folded, app),
                 look: "more \(unfolds(folded, app)) \(sign(folded, app)?.rawValue ?? -1) \(app.settings.metrics.appIcon)",
                 face: AnyView(face(folded, app)))
    }

    var body: some View {
        let metrics = app.settings.metrics, unfolds = Self.unfolds(folded, app)
        let unfold: (Anchor) -> Void = { _ in
            pendingHover?.cancel()
            HoverPreviews.shared.close()
            withAnimation(.bar) { app.showsAllApps = true }
        }
        let list: (Anchor) -> Void = { anchor in
            HoverPreviews.shared.cancel()
            pendingHover?.cancel()
            MenuPresenter.pop(menu(anchor), above: anchor)
        }
        BarItem(id: "\(prefix)apps-more", label: Self.label(folded, app), value: "\(folded.count)", isGhost: isGhost, isTall: true,
                width: metrics.appButton, height: metrics.itemHeight,
                // Menus open when the button goes down. Everything else happens when it comes up.
                actions: ItemActions(press: unfolds ? nil : list, click: unfolds ? unfold : nil, secondary: list, hover: { inside, anchor in
                    pendingHover?.cancel()
                    guard inside else { app.foldedAt = nil; return }
                    guard unfolds, app.settings.value.autoExpandApps, app.foldedAt != NSEvent.mouseLocation else { return }
                    pendingHover = Task {
                        try? await Task.sleep(for: .milliseconds(250))
                        guard !Task.isCancelled, app.settings.value.autoExpandApps, Self.unfolds(folded, app),
                              anchor.view?.window?.ignoresMouseEvents == false,
                              anchor.touchFrame.contains(NSEvent.mouseLocation), NSEvent.pressedMouseButtons == 0,
                              !BarLock.shared.dragging, !BarLock.shared.menuOpen else { return }
                        unfold(anchor)
                    }
                })) { Self.face(folded, app) }
            .onDisappear { pendingHover?.cancel() }
    }

    private func menu(_ anchor: Anchor) -> NSMenu {
        NSMenu(groups: [folded.map { button in
            let title = button.isWindow ? button.windows.first?.title : nil
            let item = ActionItem(button.entry.name, picture: app.apps.icon(button.entry), detail: title == button.entry.name ? nil : title) {
                WindowButtons.click(button, app, prefix: prefix, from: anchor)
            }
            if let badge = app.badges.badges[button.entry.id] { item.badge = NSMenuItemBadge(string: badge) }
            return item
        }])
    }
}

/// Folds the closed apps away again.
struct FewerAppsButton: View {
    let app: AppState
    let prefix: String
    let isGhost: Bool
    private static func face(_ metrics: Metrics) -> some View {
        Image(systemName: "chevron.left").font(.system(size: metrics.appSymbol - 2, weight: .medium)).foregroundStyle(.secondary)
    }
    static func lensItem(_ prefix: String, _ metrics: Metrics) -> LensItem {
        LensItem(id: "\(prefix)apps-fewer", label: "Show Fewer Apps", look: "fewer \(metrics.appSymbol)", face: AnyView(face(metrics)))
    }
    var body: some View {
        let metrics = app.settings.metrics
        BarItem(id: "\(prefix)apps-fewer", label: "Show fewer apps", isGhost: isGhost, isTall: true, width: metrics.appButton, height: metrics.itemHeight,
                actions: ItemActions(click: { _ in withAnimation(.bar) { app.showsAllApps = false } })) {
            Self.face(metrics)
        }
    }
}

/// The space before the folders. An app dropped here is kept in the bar, and a folder is added. It lights up only for those.
struct KeepPlace: View {
    let app: AppState
    @State private var anchor = Anchor()
    @State private var isHovered = false
    @State private var isPressed = false
    @State private var isDropTarget = false

    var body: some View {
        let height = app.settings.metrics.itemHeight
        Capsule().fill(Color.accentColor).opacity(isDropTarget ? 1 : 0).frame(width: 3, height: app.settings.metrics.appIcon)
            .frame(width: Metrics.groupGap, height: height)
            .overlay {
                Catcher(anchor: anchor, actions: ItemActions(accepts: WindowButtons.canKeep, drop: { WindowButtons.keep($0, app) }),
                        isHovered: $isHovered, isPressed: $isPressed, isDropTarget: $isDropTarget)
            }
            .animation(.hover, value: isDropTarget)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Lifts a folder or the Trash under the pointer, exactly like the icon in `AppFace`. Nil while it rests.
    func raised(_ strength: Double?) -> some View {
        scaleEffect(1 + (strength ?? 0) * 0.16, anchor: .bottom).offset(y: strength == nil ? 0 : -2).animation(.bar, value: strength)
    }
}

/// One of the user's folders.
struct FolderButton: View {
    let app: AppState
    let prefix: String
    let path: String
    let isGhost: Bool
    let effect: HoverEffect
    @State private var isHovered = false

    private static func face(_ path: String, _ metrics: Metrics) -> some View {
        IconView(FolderFaces.icon(path), size: metrics.appIcon)
    }
    static func lensItem(_ path: String, _ prefix: String, _ metrics: Metrics, _ changes: Int) -> LensItem {
        LensItem(id: "\(prefix)folder-\(path)", label: FolderFaces.name(path), look: "\(path) \(metrics.appIcon) \(changes)", face: AnyView(face(path, metrics)))
    }

    var body: some View {
        // The number changes when a disk came or went, and then the picture is read again.
        let metrics = app.settings.metrics, url = URL(filePath: path), changes = app.apps.iconChanges, id = "\(prefix)folder-\(path)", name = FolderFaces.name(path)
        BarItem(id: id, label: name, value: "folder", isGhost: isGhost, marksHover: effect == .highlight, isTall: true,
                width: metrics.appButton, height: metrics.itemHeight,
                actions: ItemActions(
                    click: { anchor in
                        HoverPreviews.shared.cancel()
                        PopoverCenter.shared.toggle(id, from: anchor, keyboard: true) { FolderView(folder: url, app: app) }
                    },
                    secondary: { anchor in
                        HoverPreviews.shared.cancel()
                        MenuPresenter.pop(AppMenu.folder(url, app: app), above: anchor)
                    },
                    hover: { inside, _ in
                        isHovered = inside
                        if inside { HoverPreviews.shared.close() }
                    },
                    into: FolderMover.target(url, name: name),
                    accepts: WindowButtons.canKeep,
                    drop: { WindowButtons.keep($0, app) },
                    dragged: { step in
                        let folders = app.settings.value.folders
                        let new = step.phase == .ended ? BarDrag.shared.order(folders) { "\(prefix)folder-\($0)" } : folders
                        HoverPreviews.shared.cancel()
                        BarDrag.shared.follow(id, step, in: folders.map { "\(prefix)folder-\($0)" })
                        if new != folders { withAnimation(.bar) { app.settings.value.folders = new } }
                    },
                    draggedOut: {
                        let before = app.settings.value.folders, place = ItemRegistry.shared.entries[id]?.anchor
                        app.apps.removeFolder(path)
                        if let place { UndoNote.show("\(name) was removed", from: place) { app.settings.value.folders = before } }
                    })) {
            Self.face(path, metrics).id(changes).raised(isHovered && effect == .lift ? app.settings.value.hoverStrength : nil)
        }
    }
}

/// Names and pictures of folders. macOS reads them from the disk each time, so they are kept.
@MainActor enum FolderFaces {
    private static var icons: [String: NSImage] = [:]
    private static var names: [String: String] = [:]
    static func icon(_ path: String) -> NSImage {
        if let known = icons[path] { return known }
        let icon = NSWorkspace.shared.icon(forFile: URL(filePath: path).resolvingSymlinksInPath().path)
        icons[path] = icon
        return icon
    }
    static func forget() { (icons, names) = ([:], [:]) }
    static func name(_ path: String) -> String {
        if let known = names[path] { return known }
        let name = AppStore.name(of: URL(filePath: path))
        names[path] = name
        return name
    }
}

/// The Trash. Files dropped here go to the Trash, and disks are ejected.
struct TrashButton: View {
    let app: AppState
    let prefix: String
    let isGhost: Bool
    let effect: HoverEffect
    @State private var isHovered = false

    @ViewBuilder private static func face(_ app: AppState) -> some View {
        let metrics = app.settings.metrics
        if app.trash.isEjecting {
            Image(systemName: "eject.fill").font(.system(size: metrics.appSymbol, weight: .medium))
        } else {
            IconView(NSImage(named: app.trash.isFull == true ? NSImage.trashFullName : NSImage.trashEmptyName) ?? NSImage(), size: metrics.appIcon)
        }
    }
    static func lensItem(_ prefix: String, _ app: AppState) -> LensItem {
        LensItem(id: "\(prefix)trash", label: app.trash.isEjecting ? "Eject" : "Trash",
                 look: "\(app.trash.isFull == true) \(app.trash.isEjecting) \(app.settings.metrics.appIcon)", face: AnyView(face(app)))
    }

    var body: some View {
        let metrics = app.settings.metrics, id = "\(prefix)trash"
        BarItem(id: id, label: "Trash", value: app.trash.isFull.map { $0 ? "full" : "empty" } ?? "", isGhost: isGhost, marksHover: effect == .highlight, isTall: true,
                width: metrics.appButton, height: metrics.itemHeight,
                actions: ItemActions(
                    click: { _ in
                        HoverPreviews.shared.cancel()
                        app.trash.open()
                    },
                    secondary: { anchor in
                        HoverPreviews.shared.cancel()
                        MenuPresenter.pop(AppMenu.trash(app: app), above: anchor)
                    },
                    hover: { inside, _ in
                        isHovered = inside
                        guard inside else { return }
                        app.trash.refresh()
                        HoverPreviews.shared.close()
                    },
                    drop: { app.trash.recycle($0); return !$0.isEmpty },
                    dropHover: { app.trash.draggedOver() })) {
            Self.face(app).raised(isHovered && effect == .lift ? app.settings.value.hoverStrength : nil)
        }
    }
}
