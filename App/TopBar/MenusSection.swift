import AppKit
import SwiftUI
import UniBarCore

/// The menus of the app in front, and the commands the user keeps beside its name. `shown` titles are visible; the rest are in the "more menus" button.
struct MenusSection: View {
    let app: AppState
    let prefix: String
    let shown: Int
    var showsKept = true
    private var metrics: Metrics { app.settings.metrics }

    var body: some View {
        let titles = app.menus.titles
        HStack(spacing: 0) {
            if titles.isEmpty {
                let name = app.menus.app?.localizedName ?? ""
                BarItem(id: "\(prefix)menu-none", label: name, value: app.permitted ? "" : "Menus need a permission",
                        width: Metrics.width(name, strong: true) + Self.space, height: metrics.itemHeight,
                        actions: ItemActions(click: { anchor in
                            if app.permitted { app.menus.refresh(); return }
                            PopoverCenter.shared.toggle("no-menus", from: anchor) { PermissionHint() }
                        })) { Text(name).font(Font(Metrics.strongFont)).lineLimit(1) }
            }
            let visible = Array(titles.prefix(shown).enumerated())
            ForEach(visible.prefix(2), id: \.offset) { title($0, $1) }
            if showsKept { ForEach(app.menus.kept, id: \.self) { kept($0) } }
            ForEach(visible.dropFirst(2), id: \.offset) { title($0, $1) }
            if shown < titles.count {
                BarItem(id: "\(prefix)menus-more", label: "More menus", hint: "More Menus", width: metrics.trayButton, height: metrics.itemHeight,
                        actions: ItemActions(press: { _ in app.menus.open(titles.count, prefix: prefix) })) {
                    Image(systemName: "ellipsis").font(.system(size: metrics.symbol, weight: .medium))
                }
            }
        }
        .onHover { if $0 { app.menus.refresh() } }
        .onChange(of: app.menus.problem) { _, problem in
            guard let problem, let anchor = ItemRegistry.shared.entries["\(prefix)menu-1"]?.anchor else { return }
            PopoverCenter.shared.show("menu-problem", from: anchor) {
                PopoverPage(title: problem) {
                    PopoverButton("Use Its Own Menu") {
                        PopoverCenter.shared.close()
                        if app.menus.titles.count > 1 { app.menus.openOwnMenu(app.menus.titles[1]) }
                    }
                }
            }
            app.menus.forgetProblem()
        }
    }

    private func title(_ index: Int, _ line: AXMenuLine) -> some View {
        BarItem(id: "\(prefix)menu-\(index)", label: index == 0 ? "Apple menu" : line.title, value: app.menus.app?.localizedName ?? "",
                width: Self.width(line, index, metrics), height: metrics.itemHeight,
                actions: ItemActions(press: { _ in app.menus.open(index, prefix: prefix) })) {
            if index == 0 { Image(systemName: "apple.logo").font(.system(size: metrics.symbol, weight: .medium)) } else {
                Text(line.title).font(Font(index == 1 ? Metrics.strongFont : Metrics.font)).lineLimit(1).fixedSize()
            }
        }
    }

    /// A command, and not a menu: a faint shape of its own says so.
    private func kept(_ command: KeptCommand) -> some View {
        let look = metrics.smallShade, isAsleep = app.menus.asleep.contains(command), name = app.menus.name(command), width = Self.width(name)
        return BarItem(id: "\(prefix)kept-\(command.path.joined(separator: "/"))", label: name, value: isAsleep ? "Not available now" : "",
                       hint: Metrics.width(name) + Self.keptSpace > width ? name : "", width: width, height: metrics.itemHeight,
                       actions: ItemActions(click: { _ in app.menus.run(command) }, secondary: { anchor in ItemMenu.kept(command, app, above: anchor) })) {
            Text(name).font(Font(Metrics.font)).lineLimit(1).truncationMode(.tail).opacity(isAsleep ? 0.45 : 1).padding(.horizontal, 10)
                .frame(width: width - Self.keptGap, height: look.height)
                .background(.primary.opacity(0.055), in: .rect(cornerRadius: look.corner, style: .continuous))
        }
    }
    private static let keptGap: CGFloat = 4, keptSpace: CGFloat = 24, keptLimit: CGFloat = 150
    static func width(_ kept: String) -> CGFloat { min(Metrics.width(kept) + keptSpace, keptLimit) }

    /// Around the text of a menu, both sides together.
    static let space: CGFloat = 16
    static func width(_ line: AXMenuLine, _ index: Int, _ metrics: Metrics) -> CGFloat {
        index == 0 ? metrics.trayButton : Metrics.width(line.title, strong: index == 1) + space
    }
}

/// Shown in place of the menus while macOS does not let UniBar read them.
struct PermissionHint: View {
    var body: some View {
        PopoverPage(title: "UniBar cannot read menus yet") {
            PopoverNote("Allow UniBar under System & App Protection Override.")
            PopoverButton("Open Settings…") { PopoverCenter.shared.close(); Permission.ask() }
        }
    }
}
