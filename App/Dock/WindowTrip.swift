import AppKit
import SwiftUI
import UniBarCore

/// Takes the user to a window or an app from anywhere in UniBar. What went wrong shows in the launcher.
@MainActor enum WindowTrip {
    /// The launcher button on the display in use. Notes and lists open above it.
    static var home: Anchor? {
        let all = ItemRegistry.shared.entries.filter { $0.key.hasSuffix("/launcher") }.map(\.value.anchor)
        // The user can have taken the launcher out of the bar. Then the first item of the bar will do.
        return all.first { $0.screen == NSScreen.main } ?? all.first
            ?? ItemRegistry.shared.entries.values.map(\.anchor).filter { $0.screen == NSScreen.main }.min { $0.frame.minX < $1.frame.minX }
    }

    static func go(to window: OtherWindow, _ app: AppState, onSelectedDesktop: Bool = false) {
        Task {
            guard let trouble = await app.work.go(to: window, onSelectedDesktop: onSelectedDesktop) else { return }
            if let home { LauncherView.open(app, from: home, notice: trouble) } else { NSSound.beep() }
        }
    }

    /// Goes to the app or the window that has something to say.
    static func visit(_ news: AppNews, _ app: AppState) {
        app.news.seen(news.app, window: news.window.map { CGWindowID($0) })
        if let window = news.window.flatMap({ id in app.work.all.first { $0.id == id } }) { go(to: window, app); return }
        if let entry = app.apps.entries.first(where: { $0.id == news.app }) { app.apps.activate(entry) }
    }

    /// The shortcut. One app: straight there. Several: a list, and the same keys again take the first one.
    static func needsYou(_ app: AppState) {
        let list = app.news.desk.list
        guard let first = list.first else { NSSound.beep(); return }
        guard list.count > 1, PopoverCenter.shared.openID != NeedsYouList.id, let home else {
            PopoverCenter.shared.close()
            visit(first, app)
            return
        }
        PopoverCenter.shared.isByKeyboard = true
        PopoverCenter.shared.show(NeedsYouList.id, from: home) { NeedsYouList(app: app) }
        PopoverCenter.shared.isByKeyboard = false
    }
}

/// Every app that has something to say, the most urgent first.
struct NeedsYouList: View {
    static let id = "needs-you"
    let app: AppState

    var body: some View {
        PopoverPage(title: "Needs You") {
            ForEach(app.news.desk.list.prefix(10)) { news in
                let row = NewsRow(news, app)
                PopoverRow(title: row.title, detail: row.detail, action: { PopoverCenter.shared.close(); WindowTrip.visit(news, app) }) {
                    IconView(row.icon, size: 18)
                }
            }
        }
    }
}

/// One piece of news in words.
struct NewsRow: Identifiable {
    let news: AppNews
    /// The window when one is meant, otherwise the app.
    let title: String
    let app: String
    let detail: String
    let icon: NSImage
    var id: String { news.id }

    @MainActor init(_ news: AppNews, _ state: AppState) {
        self.news = news
        let entry = state.apps.entries.first { $0.id == news.app }, name = entry?.name ?? news.app
        let window = news.window.flatMap { state.windows.title(of: CGWindowID($0)) }.map { WindowName.clean($0, app: name) } ?? ""
        (app, title) = (name, window.isEmpty ? name : window)
        detail = NewsText.row(news.sign, badge: state.badges.badges[news.app])
        icon = entry.map { state.apps.icon($0) } ?? NSWorkspace.shared.icon(for: .application)
    }
}

/// Counts what the user opens or brings forward anywhere in UniBar. A window that takes a moment to appear checks it,
/// so that it does not come up over a later choice.
@MainActor enum UserChoice {
    private(set) static var count = 0
    static func made() { count += 1 }
}
