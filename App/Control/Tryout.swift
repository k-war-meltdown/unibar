#if DEBUG
import AppKit
import ScreenCaptureKit
import SwiftUI
import UniBarCore

/// Debug builds only: `--try` uses every kind of interaction once and writes down what happened, with pictures of the bar.
/// Every switch is put back afterwards.
@MainActor enum Tryout {
    private static var out = ""
    private static var folder = URL.temporaryDirectory
    private static var app: AppState { .shared }

    static func run(into place: URL) async -> String {
        folder = place
        out = ""
        await picture("0-bar")
        await hover()
        await unfold()
        await popovers()
        await menus()
        await previews()
        await frontApp()
        await desktops()
        await tray()
        await switches()
        return out
    }

    /// `--notices`: one silent test notification, and Notification Center.
    static func notices(into place: URL) async -> String {
        folder = place
        out = ""
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first?.processIdentifier
        else { return "no Notification Center" }
        func watch(_ name: String, for seconds: Double) async {
            let start = Date.now
            var last = "", isRead = false
            while -start.timeIntervalSinceNow < seconds {
                let now = NoticeMover.window(of: pid).map { "\($0.frame)" } ?? "none"
                if now != last { note("\(name) \(Int(-start.timeIntervalSinceNow * 1000)) ms: \(now)"); last = now }
                if !isRead, -start.timeIntervalSinceNow > 1.5 {
                    isRead = true
                    note("trace \(NoticeMover.shared.trace), center \(NoticeMover.shared.isCenterOpen), top bar hidden \(TopBarHider.shared.isHiding)")
                    note(await AXClient.shared.tree(pid))
                    await picture("notice-\(name)", height: 1000)
                }
                await wait(8)
            }
        }
        _ = await ControlWork.script("display notification \"This is only a test.\" with title \"UniBar test\"")
        await watch("banner", for: 6.5)
        note("press clock \(await NativeItem.press("clock"))")
        await watch("center", for: 3)
        if NoticeMover.window(of: pid) != nil { note("press clock again \(await NativeItem.press("clock"))") }     // a click may have closed it
        await watch("closing", for: 1.4)
        await wait(1200)
        note("top bar hidden after closing \(TopBarHider.shared.isHiding)")
        return out
    }

    /// `--wifi`: presses the switch of the Wi-Fi page again and again, and checks the popover each time. Wi-Fi is put back as it was.
    static func wifiPage(into place: URL) async -> String {
        folder = place
        out = ""
        let wifi = app.wifi, wasOn = wifi.state.isOn
        guard let item = anchor("/wifi") ?? anchor("/controls") else { return "no button" }
        ControlPopover.wifi(app, "test-", item.anchor)
        await wait(600)
        // Real clicks on the switch, inside UniBar only. The content has to be exactly as high as its window each time.
        for (i, pause) in [900, 900, 900, 900, 60, 60, 900].enumerated() {
            if PopoverCenter.shared.openID != "test-wifi" {          // a click somewhere else closes it
                note("open now: \(PopoverCenter.shared.openID ?? "nothing"), so it is opened again")
                ControlPopover.wifi(app, "test-", item.anchor)
                await wait(500)
            }
            let place = PopoverCenter.shared.frame
            guard let panel = NSApp.windows.first(where: { $0 is BarPanel && $0.isVisible && $0.frame.minX == place.minX && $0.frame.minY == place.minY }) else {
                note("switch \(i): no window at \(place), but \(NSApp.windows.filter(\.isVisible).map(\.frame))"); continue
            }
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let spot = NSPoint(x: panel.frame.width - 36, y: panel.frame.height - 24)
                if let event = NSEvent.mouseEvent(with: type, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
            await wait(pause)
            let content = (panel.contentView as? NSGlassEffectView)?.contentView?.frame.height ?? 0
            note("switch \(i): on \(wifi.state.isOn), window \(panel.frame.height), content \(content), \(content == panel.frame.height ? "fits" : "CUT OFF")")
        }
        // Off and on again while the search runs, as a person does it. Names are counted, never written down.
        if !wifi.state.isOn { wifi.setPower(true) }
        let start = Date.now
        var last = -1
        while -start.timeIntervalSinceNow < 24 {
            if PopoverCenter.shared.openID != "test-wifi" { ControlPopover.wifi(app, "test-", item.anchor) }
            let count = wifi.networks.filter { !$0.name.isEmpty }.count
            if count != last { note("\(Int(-start.timeIntervalSinceNow)) s: \(count) networks with a name, searching \(wifi.isScanning)"); last = count }
            if count > 0, !wifi.isScanning { break }
            await wait(200)
        }
        await wait(300)
        note("content \(PopoverCenter.shared.frame.height) high, known \(wifi.networks.filter(\.isKnown).count), open \(wifi.networks.filter(\.isOpen).count)")
        note("wifi on \(wifi.state.isOn) connected \(wifi.state.isConnected) location \(wifi.location.rawValue) asking \(wifi.isAsking) \(wifi.problem ?? "")")
        if wifi.state.isOn != wasOn { wifi.setPower(wasOn) }
        await wait(1500)
        note("wifi back to \(wifi.state.isOn), was \(wasOn)")
        PopoverCenter.shared.close()
        return out
    }

    /// The quiet test, `--quiet`: nothing opens, moves or switches while the user works. Only at the very end the app-control
    /// pill is pressed once, because nothing else can tell whether Apple's own panel opens.
    static func quietly(into place: URL) async -> String {
        folder = place
        out = ""
        await wait(3000)
        note("pills \(app.tray.pills.map { "\($0.id) '\($0.text)' \($0.frame)" }), real pictures there: \(PillCamera.shared.pictures.mapValues(\.size))")
        note("tray \(app.tray.visible.map { app.tray.name($0) }), front \(app.apps.frontID ?? "-"), desktops problem \(app.desktops.problem ?? "none")")
        // The audio panel opens on a desktop that does not show, so this disturbs nobody. Nothing in it is pressed.
        await pages()
        return out
    }

    /// Pictures of the settings pages, drawn in a window outside of every display.
    private static func pages() async {
        for tab in SettingsTab.allCases {
            let navigation = SettingsNavigation()
            navigation.tab = tab
            let window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 760, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = NSHostingView(rootView: SettingsView(app: app, navigation: navigation))
            window.contentView = view
            window.setFrameOrigin(NSPoint(x: -9000, y: -9000))
            window.orderBack(nil)
            await wait(900)
            if let map = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: map)
                try? map.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "page-\(tab.rawValue).png"))
            }
            window.orderOut(nil)
            window.contentView = nil
        }
    }

    /// Every ready-made style and size once, with a picture of the real bar. The user's own style comes back at the end.
    private static func styles() async {
        let was = app.settings.value
        await picture("style-own", height: 130)
        for style in ReadyStyle.allCases {
            style.apply(to: &app.settings.value)
            await wait(700)
            await picture("style-\(style.rawValue)", height: 130)
        }
        app.settings.value = was
        for size in [BarSize.small, .large] {
            app.settings.value.size = size
            await wait(900)
            await picture("size-\(size.rawValue)", height: 130)
        }
        app.settings.value = was
        await wait(500)
    }

    /// Turns each pill off and on again, as the settings do.
    private static func pillSwitches() async {
        for (name, path) in [("Now Playing", \UniBarSettings.showNowPlaying), ("App control", \UniBarSettings.showAppControl)] {
            let was = app.settings.value[keyPath: path]
            app.settings.value[keyPath: path] = false
            await wait(500)
            let off = app.tray.pills.map { $0.isProtected ? "control" : "audio" }
            app.settings.value[keyPath: path] = true
            await wait(900)
            let on = app.tray.pills.filter { anchor("/\($0.id)") != nil }.map { $0.isProtected ? "control" : "audio" }
            app.settings.value[keyPath: path] = was
            note("switch \(name): off shows \(off), on shows \(on)")
        }
    }

    /// Ten seconds forward and back, then a click on the timeline where it already is.
    private static func audioControls() async {
        guard let pill = app.tray.pills.first(where: { !$0.isProtected }), let anchor = anchor("/\(pill.id)")?.anchor else { note("audio: nothing plays"); return }
        app.tray.open(pill, from: anchor)
        await wait(900)
        for index in [3, 1] {
            let all = await PillPanel.shared.buttons(), before = await PillPanel.shared.timeline()?.value ?? -1
            guard all.indices.contains(index) else { note("audio: buttons \(all.map(\.name)), \(PillPanel.shared.trace)"); return }
            PillPanel.shared.tap(CGPoint(x: all[index].frame.midX, y: all[index].frame.midY))
            await wait(1300)
            note("audio: \(all[index].name): \(Int(before)) to \(Int(await PillPanel.shared.timeline()?.value ?? -1))")
        }
        if let line = await PillPanel.shared.timeline(), line.high > 0 {
            let x = line.frame.minX + line.frame.width * line.value / line.high
            PillPanel.shared.tap(CGPoint(x: x, y: line.frame.midY))
            await wait(1300)
            note("audio: timeline clicked at \(Int(line.value)) of \(Int(line.high)): now \(Int(await PillPanel.shared.timeline()?.value ?? -1))")
        }
        await own("audio")
        PillPanel.shared.hide("end")
    }

    /// The first two apps from outside, twice each.
    private static func widgets() async {
        for id in app.tray.icons.map(\.id).filter({ !$0.hasPrefix("com.apple.") }).prefix(2) {
            guard let icon = app.tray.icons.first(where: { $0.id == id }), let anchor = (anchor("tray-\(id)") ?? anchor("tray-more"))?.anchor else { continue }
            for round in 1...2 {
                app.tray.open(icon, from: anchor)
                await wait(1200)
                note("\(app.tray.name(icon)) \(round): open \(app.tray.opener.openID == id), \(app.tray.opener.trace), jumping \(Learned.shared.jumping[id] != nil)")
                app.tray.open(icon, from: anchor)
                await wait(1500)
            }
        }
    }

    /// A picture of UniBar's own panel. Unlike a screenshot it does not make macOS take pills out of its bar.
    private static func own(_ name: String) async {
        for window in NSApp.windows where window.isVisible && window.level == .popUpMenu {
            if let image = await WindowCamera.picture(of: CGWindowID(window.windowNumber), sharp: true, urgent: false) { save(image, name) }
        }
    }

    private static func note(_ text: String) { out += text + "\n" }
    private static func wait(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }
    private static func anchor(_ part: String) -> (id: String, anchor: Anchor)? {
        ItemRegistry.shared.entries.first { $0.key.contains(part) && $0.value.anchor.screen == NSScreen.screens.first }.map { ($0.key, $0.value.anchor) }
    }

    /// The lower part of the main display, where UniBar is.
    private static func picture(_ name: String, height: CGFloat = 620) async {
        guard CGPreflightScreenCaptureAccess(), let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { return }
        let setup = SCStreamConfiguration(), size = display.frame.size
        setup.sourceRect = CGRect(x: 0, y: size.height - height, width: size.width, height: height)
        setup.width = Int(size.width)
        setup.height = Int(height)
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: setup)
        else { return }
        save(image, name)
    }
    private static func save(_ image: CGImage, _ name: String) {
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: folder.appending(path: "\(name).png"))
    }

    private static func hover() async {
        guard let bar = anchor("app-com.apple.finder"), let trash = anchor("/trash") else { note("hover: no row"); return }
        let prefix = String(bar.id.prefix { $0 != "/" }) + "/", y = bar.anchor.frame.midY
        var x = bar.anchor.frame.midX, longest = 0.0, last = Date.now
        var steps = 0
        while x < trash.anchor.frame.midX {
            DockLens.shared.moved(to: NSPoint(x: x, y: y), on: prefix)
            await wait(8)
            longest = max(longest, -last.timeIntervalSinceNow)
            last = .now
            x += 3
            steps += 1
            if steps == 40 { await picture("1-hover") ; last = .now }
        }
        note("hover: \(steps) steps, longest pause of the main thread \(Int(longest * 1000)) ms, lens drew: \(DockLens.shared.drawing != nil)")
        DockLens.shared.left(prefix)
        await wait(700)
        note("hover: at rest again: \(DockLens.shared.drawing == nil)")
    }

    /// Opens and closes the three dots with the pointer on them, and takes a picture on the way.
    private static func unfold() async {
        guard let dots = anchor("apps-more") else { note("unfold: no dots"); return }
        let prefix = String(dots.id.prefix { $0 != "/" }) + "/", point = NSPoint(x: dots.anchor.frame.midX, y: dots.anchor.frame.midY)
        DockLens.shared.isHeld = true
        defer { DockLens.shared.isHeld = false }
        DockLens.shared.moved(to: point, on: prefix)
        await wait(400)
        dots.anchor.actions.press?(dots.anchor)
        for i in 1...3 { await wait(70); await picture("1-unfold-\(i)", height: 110) }
        await wait(500)
        await picture("1-unfold-4", height: 110)
        note("unfold: \(app.showsAllApps)")
        withAnimation(.bar) { app.showsAllApps = false }
        await wait(80)
        await picture("1-unfold-5", height: 110)
        DockLens.shared.left(prefix)
        await wait(500)
    }

    private static func popovers() async {
        for name in ["/launcher", "/controls", "/clock", "tray-more", "desktop-0"] {
            guard let item = anchor(name) else { note("popover \(name): no button"); continue }
            let start = Date.now
            (item.anchor.actions.click ?? item.anchor.actions.press)?(item.anchor)
            let took = -start.timeIntervalSinceNow * 1000
            await wait(450)
            note("popover \(name): \(PopoverCenter.shared.openID ?? "did not open") after \(Int(took)) ms, gap \(PopoverCenter.shared.frame.minY - item.anchor.barTop)")
            await picture("2-popover-\(name.replacingOccurrences(of: "/", with: ""))")
            PopoverCenter.shared.close()
            await wait(200)
        }
    }

    private static func menus() async {
        for index in 0..<min(app.menus.titles.count, 12) {
            guard let item = anchor("menu-\(index)") else { continue }
            let start = Date.now
            item.anchor.actions.press?(item.anchor)
            var window: NSWindow?
            for _ in 0..<100 where window == nil {
                await wait(5)
                window = NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("Menu") }
            }
            let took = Int(-start.timeIntervalSinceNow * 1000)
            await wait(150)
            if let window { note("menu \(index): after \(took) ms, gap \(window.frame.minY - item.anchor.barTop)") } else {
                let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
                let own = list.filter { $0[kCGWindowOwnerPID as String] as? pid_t == getpid() && $0[kCGWindowLayer as String] as? Int == 101 }
                note("menu \(index): \(own.map { "\($0[kCGWindowBounds as String] ?? "")".replacingOccurrences(of: "\n", with: "") }) bar top \(item.anchor.barTop)")
            }
            if index == 1 { await picture("3-menu") }
            MenuPresenter.current?.cancelTracking()
            await wait(250)
        }
    }

    private static func previews() async {
        for (i, window) in app.windows.windows.prefix(4).enumerated() {
            let start = Date.now, image = await WindowPreview.image(of: window)
            let size = image.map { "\($0.width)x\($0.height)" } ?? "none"
            note("preview of \(window.appName): \(size) for \(window.frame.size) after \(Int(-start.timeIntervalSinceNow * 1000)) ms")
            if let image { save(image, "4-preview-\(i)") }
        }
    }

    private static func frontApp() async {
        let first = app.apps.frontID, open = app.apps.entries.filter { $0.pid != nil && !app.windows.windows(of: $0.pid!).isEmpty }
        for entry in open.filter({ $0.id != first }).prefix(2) + open.filter({ $0.id == first }) {
            guard let pid = entry.pid else { continue }
            let start = Date.now
            _ = await AXClient.shared.bringForward(pid)
            for _ in 0..<200 where app.apps.frontID != entry.id { await wait(5) }
            note("front app \(entry.name): marked \(app.apps.frontID == entry.id) after \(Int(-start.timeIntervalSinceNow * 1000)) ms")
            await wait(300)
        }
    }

    private static func desktops() async {
        let display = CGMainDisplayID(), count = app.desktops.count(on: display)
        guard count > 1, let start = app.desktops.current(on: display) else { note("desktops: only \(count)"); return }
        for target in [start == 0 ? 1 : 0, start] {
            let began = Date.now, before = app.windows.windows.map(\.id)
            app.desktops.go(to: target, on: display)
            var marked = 0, listed = 0
            for _ in 0..<150 {
                let time = Int(-began.timeIntervalSinceNow * 1000)
                if marked == 0, app.desktops.current(on: display) == target { marked = max(1, time) }
                if listed == 0, app.windows.windows.map(\.id) != before { listed = max(1, time) }
                await wait(10)
            }
            note("desktop \(target + 1): marked after \(marked) ms, its windows after \(listed) ms, \(app.desktops.report), problem \(app.desktops.problem ?? "none")")
        }
    }

    private static func tray() async {
note("pills: \(app.tray.pills.map { "\($0.id) '\($0.text)' \($0.frame)" }), real pictures \(PillCamera.shared.pictures.keys.sorted())")
        for icon in app.tray.pills + app.tray.visible.filter({ $0.symbol == nil }).prefix(8) {
            guard let anchor = (icon.pillOwner == nil ? anchor("tray-\(icon.id)") : anchor("/\(icon.id)"))?.anchor ?? anchor("tray-more")?.anchor else { continue }
            app.tray.open(icon, from: anchor)
            let start = Date.now
            var seen: [String] = []
            for _ in 0..<150 {
                await wait(8)
                let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
                func frames(_ pid: pid_t, _ layers: ClosedRange<Int>) -> [CGRect] {
                    list.filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid && layers.contains($0[kCGWindowLayer as String] as? Int ?? 0) }
                        .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
                }
                let own = getpid(), owners = icon.pillOwner == nil ? [icon.pid] : Set(list.compactMap { $0[kCGWindowOwnerPID as String] as? pid_t }).filter { $0 != own }
                let all = owners.flatMap { frames($0, 1...2000) }.filter { icon.pillOwner == nil || $0.minY < 60 || $0.width < 600 }
                let windows = all.filter { $0.width > 40 && $0.height > 20 && !($0.height <= 40 && $0.width > 700) }, covers = frames(getpid(), 102...102)
                for window in windows {
                    // What can be seen of the window, without an invisible border and the strip of the top bar.
                    let display = LivePicture.flipped(NSScreen.screens[0].frame), border = CopyPlace.border(of: window, display: display)
                    let part = window.insetBy(dx: border, dy: border).intersection(display.insetBy(dx: 0, dy: 26))
                    let isLow = window.minY > 60, isCovered = covers.contains { $0.contains(part) }
                    let text = "\(isLow ? "below" : isCovered ? "top, covered" : "TOP, VISIBLE") \(window.integral)"
                    if seen.last?.hasSuffix(text) != true { seen.append("\(Int(-start.timeIntervalSinceNow * 1000)) ms \(text)") }
                }
            }
            note("tray \(app.tray.name(icon)) (\(icon.id)), copy \(LiveCopy.shared.status):\n    " + seen.joined(separator: "\n    "))
            await picture("5-tray-\(icon.id.replacingOccurrences(of: ":", with: "-"))", height: 1000)
            app.tray.open(icon, from: anchor)
            await wait(900)
        }
    }

    private static func switches() async {
        for name in [MacSwitch.stage, MacSwitch.dock] {
            let icon = app.tray.icons.first { $0.id.localizedCaseInsensitiveContains(name.split(separator: ".").last ?? "") }
            for _ in 0..<2 {
                await MacSwitch.shared.flip(name, icon: icon)
                note("switch \(MacSwitch.shared.report), in the bar: \(icon != nil), stage \(MacSwitch.shared.stageManager) dock hides \(MacSwitch.shared.dockHides)")
                await wait(900)
            }
        }
    }
}
#endif
