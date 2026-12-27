#if DEBUG
import AppKit
import SwiftUI
import UniBarCore

/// Debug builds only: shows the building blocks in both appearances, and what UniBar finds in the real top bar.
@MainActor final class ControlWindow {
    static let shared = ControlWindow()
    private var window: NSWindow?

    func show(app: AppState) {
        let window = window ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 640), styleMask: [.titled, .closable, .resizable],
                                        backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "UniBar Control"
        window.contentView = NSHostingView(rootView: GalleryView(app: app))
        if self.window == nil { window.center() }
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

/// Debug builds only: `--snapshot folder` writes UniBar's own windows as pictures, without the glass behind them.
@MainActor enum Snapshot {
    static func runIfAsked() {
        let arguments = CommandLine.arguments
        if arguments.contains("--ask-screen") { CGRequestScreenCaptureAccess() }
        guard let i = arguments.firstIndex(of: "--snapshot"), arguments.indices.contains(i + 1) else { return }
        let folder = URL(filePath: arguments[i + 1])
        Task {
            try? await Task.sleep(for: .seconds(6))
            try? await report().write(to: folder.appending(path: "report.txt"), atomically: true, encoding: .utf8)
            if arguments.contains("--open-tray") {
                try? await trayTest().write(to: folder.appending(path: "tray.txt"), atomically: true, encoding: .utf8)
            }
            if arguments.contains("--quiet") {
                try? await Tryout.quietly(into: folder).write(to: folder.appending(path: "try.txt"), atomically: true, encoding: .utf8)
            }
            if arguments.contains("--notices") {
                try? await Tryout.notices(into: folder).write(to: folder.appending(path: "notices.txt"), atomically: true, encoding: .utf8)
            }
            if arguments.contains("--wifi") {
                try? await Tryout.wifiPage(into: folder).write(to: folder.appending(path: "wifi.txt"), atomically: true, encoding: .utf8)
            }
            if arguments.contains("--continue") {
                try? await ContinueTry.run(into: folder).write(to: folder.appending(path: "continue.txt"), atomically: true, encoding: .utf8)
            }
            if arguments.contains("--try") {
                try? await Tryout.run(into: folder).write(to: folder.appending(path: "try.txt"), atomically: true, encoding: .utf8)
            }
            if arguments.contains("--all-apps") {
                AppState.shared.showsAllApps = true
                try? await Task.sleep(for: .seconds(1))
            }
            for window in NSApp.windows where window.isVisible {
                guard let view = window.contentView, let map = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: map)
                try? map.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "window-\(window.windowNumber).png"))
            }
        }
    }
}

extension Snapshot {
    /// What macOS lets UniBar see, for finding out why something is missing.
    static func report() async -> String {
        let app = AppState.shared
        var out = "permission \(Permission.isGiven) screen \(CGPreflightScreenCaptureAccess()) mode \(app.bars.machine.mode) guard \(app.bars.machine.guardRunning)\n"
        out += "menus of \(app.menus.app?.localizedName ?? "-"): \(app.menus.titles.map(\.title))\n"
        if let edit = app.menus.titles.first(where: { $0.title == "Edit" })?.submenu {
            for l in await AXClient.shared.lines(ofMenu: edit) {
                out += "  \(l.title) | \(l.character ?? "-") mods \(l.modifiers) glyph \(l.glyph ?? -1) alt \(l.isAlternate) on \(l.isEnabled)\n"
            }
        }
        out += "tray \(app.tray.icons.map { "\($0.id) '\($0.text)' \($0.frame)" }.joined(separator: "\n  "))\n"
        out += "\nshown \(app.tray.visible.map { app.tray.name($0) }) windows \(app.windows.windows.map(\.title))\n"
        if let apple = app.menus.titles.first?.submenu {
            for l in await AXClient.shared.lines(ofMenu: apple) { out += "  \(l.title) | \(l.character ?? "-") mods \(l.modifiers) alt \(l.isAlternate)\n" }
        }
        for a in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent") {
            out += await AXClient.shared.tree(a.processIdentifier)
        }
        return out
    }
}

extension Snapshot {
    /// Opens two harmless tray panels as a click would, and notes where they appear.
    static func trayTest() async -> String {
        let app = AppState.shared
        var out = ""
        func list(_ pid: pid_t) -> [String] {
            (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
                .filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid }
                .map { "#\($0[kCGWindowNumber as String] ?? 0) layer \($0[kCGWindowLayer as String] ?? 0) \($0[kCGWindowBounds as String] ?? "")"
                    .replacingOccurrences(of: "\n", with: "") }
        }
        if let icon = app.tray.icons.first(where: { !$0.id.hasPrefix("com.apple.") }),
           let anchor = ItemRegistry.shared.entries.first(where: { $0.key.contains("tray-") })?.value.anchor {
            app.tray.open(icon, from: anchor)
            for _ in 1...6 {
                try? await Task.sleep(for: .milliseconds(500))
                let own = NSApp.windows.filter { $0.isVisible && $0.level == .popUpMenu }.map { "\($0.frame) picture \($0.contentView?.layer?.contents != nil)" }
                out += "\(LiveCopy.shared.status) | app \(list(icon.pid)) | copy \(own)\n"
            }
            app.tray.open(icon, from: anchor)
        }
        return out
    }
}

extension AXClient {
    func tree(_ pid: pid_t) -> String {
        var out = "", count = 0
        func walk(_ n: AXNode, _ d: Int) {
            count += 1
            guard count < 400 else { return }
            var owner: pid_t = 0
            AXUIElementGetPid(n.element, &owner)
            out += String(repeating: "  ", count: d) + "\(text(n, kAXRoleAttribute) ?? "?")/\(text(n, kAXSubroleAttribute) ?? "") "
            out += "pid \(owner) id '\(text(n, kAXIdentifierAttribute) ?? "")' "
            out += "t '\(text(n, kAXTitleAttribute) ?? "")' d '\(text(n, kAXDescriptionAttribute) ?? "")' \(frame(n) ?? .zero) \(actions(n))\n"
            if d < 12 { children(n).forEach { walk($0, d + 1) } }
        }
        let root = app(pid)
        var names: CFArray?
        AXUIElementCopyAttributeNames(root.element, &names)
        out += "agent attributes \(names as? [String] ?? [])\n"
        for a in [kAXExtrasMenuBarAttribute, kAXMenuBarAttribute] { if let bar = child(root, a) { out += "[\(a)]\n"; walk(bar, 0) } }
        walk(root, 0)
        return out
    }
}

private struct GalleryView: View {
    let app: AppState
    @State private var width = 2544.0
    @State private var macIcons: [MacIcon] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 0) { sample.environment(\.colorScheme, .light); sample.environment(\.colorScheme, .dark) }
                Text("Smart space").font(.headline)
                Slider(value: $width, in: 500...2600) { Text("Width \(Int(width))") }
                Text(space).monospaced().font(.caption)
                AttentionTest()
                InvisibleBarTest()
                Text("Icons UniBar finds").font(.headline)
                ForEach(app.tray.icons) { Text("\(app.tray.name($0)) | \($0.text) | \($0.label) | x \(Int($0.frame.minX))").font(.caption) }
                Button("List macOS's own icons") { Task { macIcons = await NativeItem.all() } }
                ForEach(Array(macIcons.enumerated()), id: \.offset) { Text("\($1.identifier) | \($1.title) | x \(Int($1.frame.minX))").font(.caption) }
            }
            .padding(20).textSelection(.enabled)
        }
    }

    private var sample: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                BarItem(id: "g1", label: "Normal", width: 44, height: 36, actions: ItemActions()) { Image(systemName: "star") }
                BarItem(id: "g2", label: "Active", isActive: true, showsDot: true, width: 44, height: 36, actions: ItemActions()) { Image(systemName: "star.fill") }
            }
            PopoverPage(title: "Popover", width: 250) {
                PopoverRow("Row", symbol: "wifi", detail: "Detail") {}
                PopoverRow("Selected", symbol: "checkmark.seal", isSelected: true) {}
                PopoverRow("Not available", symbol: "xmark", isEnabled: false) {}
            }
        }
        .padding().background(Color(nsColor: .windowBackgroundColor))
    }

    /// A crowded example: 20 menus, 12 windows, 15 icons.
    private var space: String {
        let menus = SpacePlan.folding([30] + Array(repeating: 62, count: 20), keep: 2, more: 32)
        let windows = [2160.0, 1320, 528] + SpacePlan.folding(Array(repeating: 44, count: 7), keep: 3, more: 44)
        let tray = SpacePlan.folding(Array(repeating: 28, count: 15), keep: 5, more: 28) + [28]
        let plan = SpacePlan(sections: [.init(id: .menus, widths: menus), .init(id: .windows, widths: windows), .init(id: .media, widths: [160, 36]),
                                        .init(id: .tray, widths: tray), .init(id: .clock, widths: [140, 50])], gap: 8,
                             steps: CompactStep.steps(trayLevels: tray.count, windowLevels: windows.count, menuLevels: menus.count))
        let stop = plan.next(from: nil, width: width)
        return "state \(stop) of \(plan.stops.count - 1), uses \(Int(plan.totals[stop]))\n"
            + SectionID.allCases.compactMap { id in plan.stops[stop][id].map { "\(id.rawValue) \($0)" } }.joined(separator: "  ")
    }
}

/// Starts the one-minute test of the invisible top bar.
private struct InvisibleBarTest: View {
    var body: some View {
        let test = TopBarTest.shared
        VStack(alignment: .leading, spacing: 4) {
            if test.secondsLeft > 0 {
                Button("Stop: \(test.secondsLeft) seconds left") { test.stop() }
            } else {
                Button("Make the real top bar invisible for one minute") { test.start() }
            }
            if !test.note.isEmpty { Text(test.note).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// Asks for attention like an app with news would, to see whether the Dock stays hidden.
private struct AttentionTest: View {
    @State private var isWaiting = false
    var body: some View {
        LabeledContent("Switch to another app before it fires") {
            Button("Ask for attention in 5 seconds") {
                isWaiting = true
                Task {
                    try? await Task.sleep(for: .seconds(5))
                    NSApp.requestUserAttention(.criticalRequest)
                    isWaiting = false
                }
            }
            .disabled(isWaiting)
        }
    }
}
#endif
