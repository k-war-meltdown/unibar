import AppKit
import UniBarCore

/// Runs a line such as "claude left safari right" and can take it back.
@MainActor enum Arranger {
    private struct Moved { let window: WindowInfo; let frame: CGRect; let wasMinimized: Bool }

    /// Stage Manager shows one group at a time, so two windows of different apps cannot stand beside each other in it.
    static func leavesStage(_ steps: [LineStep]) -> Bool {
        MacSwitch.shared.stageManager && steps.count { if case .place = $0 { true } else { false } } > 1
    }

    static func run(_ steps: [LineStep], _ app: AppState, from anchor: Anchor) async {
        MacSwitch.shared.refresh()
        let leaves = leavesStage(steps)
        if leaves {
            await MacSwitch.shared.set(MacSwitch.stage, to: false, in: app.tray)
            try? await Task.sleep(for: .milliseconds(700))          // the windows come back from the side first
        }
        var opened: Set<String> = [], moved: [Moved] = [], trouble: [String] = []
        for case .open(let item) in steps {
            opened.insert(item.id)
            if let entry = entry(item, app) { app.apps.open(entry) }
        }
        for case .place(let item, let zone) in steps {
            guard let window = await window(of: item, app, isNew: opened.contains(item.id)) else {
                trouble.append(isElsewhere(item, app) ? "\(item.name) is on another desktop" : "\(item.name) has no window")
                continue
            }
            let wasMinimized = window.isMinimized
            if wasMinimized { await restore(window, app) }
            if let frame = await app.snapper.arrange(window, to: zone) { moved.append(Moved(window: window, frame: frame, wasMinimized: wasMinimized)) } else {
                trouble.append("\(item.name) did not move")
            }
        }
        // The first app of the line ends up in front, and nothing covers the others.
        for window in moved.reversed() {
            app.windows.focus(window.window)
            try? await Task.sleep(for: .milliseconds(120))
        }
        // An app that comes forward closes every popover, so the note with Undo waits until the first one is there.
        if let first = moved.first?.window.pid {
            for _ in 0..<30 where !app.windows.isInFront(first) { try? await Task.sleep(for: .milliseconds(50)) }
            try? await Task.sleep(for: .milliseconds(150))
        }
        let done = moved.isEmpty ? [] : [moved.count == 1 ? "1 window moved" : "\(moved.count) windows moved"]
        guard !moved.isEmpty || leaves else { UndoNote.tell(trouble.joined(separator: ". "), from: anchor); return }
        UndoNote.show((done + trouble).joined(separator: ". "), from: anchor) {
            Task {
                for window in moved {
                    await app.snapper.putBack(window.window, to: window.frame)
                    if window.wasMinimized { app.windows.minimize(window.window) }
                }
                if leaves { await MacSwitch.shared.set(MacSwitch.stage, to: true, in: app.tray) }
            }
        }
    }

    private static func entry(_ item: LineApp, _ app: AppState) -> AppEntry? {
        if let entry = app.apps.entries.first(where: { $0.id == item.id }) { return entry }
        return app.catalog.apps.first { $0.id == item.id }.map { AppEntry(id: $0.id, name: $0.name, url: $0.url, pid: nil, isPinned: false, isRecent: false) }
    }

    /// The window of the app that was used last, and an open one before a minimized one. An app without any gets a new one.
    private static func window(of item: LineApp, _ app: AppState, isNew: Bool) async -> WindowInfo? {
        func find() -> WindowInfo? {
            let place = Dictionary(app.windows.recent.enumerated().map { ($0.element, $0.offset) }) { first, _ in first }
            return app.windows.windows.filter { NewsStore.id($0.pid) == item.id && $0.isStandard && !$0.isFullScreen }
                .min { ($0.isMinimized ? 1 : 0, place[$0.id] ?? .max) < ($1.isMinimized ? 1 : 0, place[$1.id] ?? .max) }
        }
        if let window = find() { return window }
        await app.work.lookElsewhere()
        if !isNew {
            guard !isElsewhere(item, app), let entry = entry(item, app) else { return nil }
            app.apps.open(entry)
        }
        for _ in 0..<80 {
            try? await Task.sleep(for: .milliseconds(100))
            if let window = find() {
                try? await Task.sleep(for: .milliseconds(400))          // a new window first finds its own place
                return find() ?? window
            }
        }
        return nil
    }

    private static func isElsewhere(_ item: LineApp, _ app: AppState) -> Bool { app.work.others.contains { $0.appID == item.id } }

    private static func restore(_ window: WindowInfo, _ app: AppState) async {
        app.windows.focus(window)
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(100))
            if await AXClient.shared.window(window.node)?.isMinimized == false { break }
        }
        try? await Task.sleep(for: .milliseconds(300))
    }
}
