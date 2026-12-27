#if DEBUG
import AppKit
import SwiftUI
import UniBarCore

/// Debug builds only, `--continue`: uses the launcher page in a window outside of every display. Nothing shows, opens or takes the keyboard.
/// Titles and names of the user's files are never written down, only kinds and numbers.
@MainActor enum ContinueTry {
    private static var out = ""
    private static var app: AppState { .shared }
    private static func note(_ text: String) { out += text + "\n" }
    private static func wait(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    static func run(into folder: URL) async -> String {
        out = ""
        await documents()
        await app.work.refresh()
        note("windows on other desktops: \(app.work.others.map { "\($0.app) on \($0.place.desktop.map(String.init) ?? "full screen")" })")
        await page("real", folder) { model, _ in note("real page: \(model.state), \(model.groups.map { "\($0.title) \($0.items.count)" })") }
        let was = app.settings.value
        let shots = [ArrivedFile(path: "/Example/Downloads/Invoice.pdf", added: .now.addingTimeInterval(-120)),
                     ArrivedFile(path: "/Example/Desktop/Budget screenshot.png", added: .now.addingTimeInterval(-900))]
        await app.arrivals.pretend(shots) { await app.work.pretend(example, windows) {
            app.settings.value.arrivalsAllowed = true
            app.settings.value.continuePinned = ["/Example/Plan.pages"]
            if app.settings.value.launcherPinned.isEmpty { app.settings.value.launcherPinned = ["com.apple.Safari", "com.apple.TextEdit"] }
            await page("example", folder, tryOut)
            await page("search", folder) { model, _ in
                model.query = "budg"
                await wait(1500)
                note("search: \(model.groups.map { "\($0.title) \($0.items.count)" }), selected is first: \(model.selected == model.items.first?.id)")
            }
            await page("notice", folder) { _, _ in app.work.notice = "“Budget.xlsx” is not there any more. It was moved or deleted, or its drive is not connected." }
        } }
        app.settings.value = was
        await app.work.pretend(WorkHistory(), []) { await page("learning", folder) { model, _ in note("empty page: \(model.state)") } }
        await app.arrivals.pretend(shots) { await app.work.pretend(WorkHistory(), []) {
            await page("arrivals", folder) { model, _ in note("only new files: \(model.state)") }
        } }
        app.settings.value.showContinue = false
        await page("off", folder) { model, _ in note("turned off: \(model.state)") }
        app.settings.value = was
        return out
    }

    /// Which apps tell the file of their windows.
    private static func documents() async {
        for window in app.windows.windows {
            let answer = switch await AXClient.shared.document(window.node) {
            case .address(let text): text.hasPrefix("file:") ? "a file (.\(URL(string: text)?.pathExtension ?? ""))" : "an address, not a file"
            case .none: "no document"
            case .noAnswer: "no answer"
            }
            note("\(window.appName): \(answer)")
        }
    }

    private static var example: WorkHistory {
        func file(_ name: String, _ app: String, _ hours: Double...) -> WorkFile {
            let ends = hours.sorted(by: >).map { Date.now.addingTimeInterval(-$0 * 3600) }
            return WorkFile(path: "/Example/\(name)", app: app, uses: ends.map { WorkUse($0.addingTimeInterval(-900), $0) })
        }
        return WorkHistory(files: [file("Budget.xlsx", "com.apple.Numbers", 0.08, 24),
                                   file("Icon draft with a very long name that does not fit.png", "com.apple.Preview", 1.2),
                                   file("Notes.md", "com.apple.TextEdit", 24, 48, 72), file("Report.pdf", "com.apple.Preview", 168, 336, 504),
                                   file("Plan.pages", "com.apple.TextEdit", 200),
                                   file("Main.swift", "com.apple.dt.Xcode", 5, 30), file("Old.txt", "com.apple.TextEdit", 900)])
    }
    private static var windows: [OtherWindow] {
        [OtherWindow(id: 1, title: "Budget overview", app: "Safari", place: WindowPlace(space: 1, display: 1, desktop: 2), file: nil),
         OtherWindow(id: 2, title: "", app: "Mail", place: WindowPlace(space: 1, display: 1, desktop: 2), file: nil),
         OtherWindow(id: 3, title: "", app: "Mail", place: WindowPlace(space: 1, display: 1, desktop: 2), file: nil),
         OtherWindow(id: 4, title: "Film", app: "TV", place: WindowPlace(space: 2, display: 1, desktop: nil), file: nil)]
    }

    private static func tryOut(_ model: ContinueModel, _ window: NSWindow) async {
        func rows() -> [String] { model.items.map(\.id) }
        for item in model.items { note("row: \(model.spoken(item))") }
        let start = rows()
        func field(in view: NSView?) -> NSView? { view.flatMap { $0 is NSTextField ? $0 : $0.subviews.lazy.compactMap(field).first } }
        note("search field focused: \(window.makeFirstResponder(field(in: window.contentView)))")
        press(window, 125)
        await wait(100)
        note("arrow down selects the second row: \(model.selected == start.dropFirst().first)")
        press(window, 126)
        await wait(100)
        note("arrow up goes back: \(model.selected == start.first)")
        guard let second = model.items.dropFirst().first, case .file(let row) = second else { note("no second file"); return }
        while model.selected != second.id { model.move(1) }
        await wait(200)
        press(window, 51, "\u{7f}", .command)
        await wait(400)
        note("⌘⌫ hides the file: \(!rows().contains(second.id) && app.settings.value.continueHidden.contains(row.path))")
        press(window, 6, "z", .command)
        await wait(400)
        note("⌘Z brings it back: \(rows().contains(second.id) && app.settings.value.continueHidden.isEmpty), selected: \(model.selected == second.id)")
        press(window, 35, "p", .command)
        await wait(400)
        note("⌘P pins it: \(app.settings.value.continuePinned.contains(row.path))")
        press(window, 35, "p", .command)
        await wait(400)
        note("⌘P again unpins it: \(!app.settings.value.continuePinned.contains(row.path))")
        press(window, 37, "l", .command)
        await wait(400)
        note("⌘L shows all apps: \(model.showsApps && model.groups.contains { $0.title == "All Apps" })")
        press(window, 37, "l", .command)
        await wait(400)
        note("⌘L goes back: \(rows() == start)")
    }

    /// Gives a key to this window only. It never reaches macOS or another app.
    private static func press(_ window: NSWindow, _ code: UInt16, _ text: String = "", _ flags: NSEvent.ModifierFlags = []) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                                           isARepeat: false, keyCode: code) else { return }
        if flags.contains(.command) {
            note("key \(text.isEmpty ? "\(code)" : text) taken: \(window.performKeyEquivalent(with: event))")
        } else { (window.firstResponder ?? window).keyDown(with: event) }
    }

    private static func page(_ name: String, _ folder: URL, _ action: (ContinueModel, NSWindow) async -> Void) async {
        let start = Date.now, view = LauncherView(app: app, anchor: Anchor()), model = view.model
        let took = Int(-start.timeIntervalSinceNow * 1000)
        let host = NSHostingView(rootView: view.padding(12).background(Color(nsColor: .windowBackgroundColor)).environment(\.metrics, app.settings.metrics))
        let window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 464, height: 504), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -9000, y: -9000))
        window.orderBack(nil)
        await wait(900)
        note("page \(name): ready after \(took) ms")
        await action(model, window)
        await wait(300)
        if let map = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: map)
            try? map.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "launcher-\(name).png"))
        }
        window.orderOut(nil)
        window.contentView = nil
    }
}
#endif
