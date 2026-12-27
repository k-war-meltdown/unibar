import AppKit
import SwiftUI
import UniBarCore

/// The whole bar of one display.
struct BarView: View {
    let app: AppState
    let display: CGDirectDisplayID
    let layout: BarLayout
    private var prefix: String { "\(display)/" }

    var body: some View {
        let settings = app.settings.value, metrics = app.settings.metrics
        let sections = BarLayout.sections(app, display: display)
        HStack(spacing: metrics.gap) {
            if !sections.contains(.windows) { section(sections.first); Spacer(minLength: 0) }
            ForEach(sections.contains(.windows) ? sections : Array(sections.dropFirst()), id: \.self) { id in
                if id == .windows { section(id).frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity).clipped() } else { section(id) }
            }
        }
        .padding(.horizontal, 8)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background { BarBackdrop(settings: settings, corner: settings.touchesEdges ? 0 : metrics.corner) }
        .environment(\.metrics, metrics)
        .clipped()
        .animation(.bar, value: layout.levels)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("UniBar")
    }

    @ViewBuilder private func section(_ id: SectionID?) -> some View {
        let level = id.flatMap { layout.levels[$0] } ?? 0, metrics = app.settings.metrics
        switch id {
        case .launcher:
            BarItem(id: "\(prefix)launcher", label: "Launcher", hint: "Launcher", isTall: true, width: metrics.appButton, height: metrics.itemHeight,
                    actions: ItemActions(click: { anchor in
                        PopoverCenter.shared.toggle("launcher", from: anchor, keyboard: true) { LauncherView(app: app, anchor: anchor) }
                    }, secondary: { ItemMenu.bar(app, above: $0) })) {
                Image(systemName: PopoverCenter.shared.openID == "launcher" ? "square.grid.2x2.fill" : "square.grid.2x2")
                    .font(.system(size: metrics.launcherSymbol, weight: .medium))
            }
        case .menus:
            // The first step takes the kept commands away, and only then the menus fold.
            let total = app.menus.titles.count, folds = app.menus.kept.isEmpty ? level : max(0, level - 1)
            MenusSection(app: app, prefix: prefix, shown: folds == 0 ? total : max(2, total - 1 - folds), showsKept: level == 0)
        case .workspaces: WorkspacesSection(app: app, prefix: prefix, display: display, level: level, desktopApps: layout.desktopApps)
        case .windows: WindowsSection(app: app, prefix: prefix, display: display, level: level)
        case .media: EmptyView()          // macOS's own Now Playing pill stands with the small icons
        case .tray: TraySection(app: app, prefix: prefix, level: level)
        case .clock:
            ClockSection(app: app, prefix: prefix, compact: level > 0)
        case nil: EmptyView()
        }
    }
}
