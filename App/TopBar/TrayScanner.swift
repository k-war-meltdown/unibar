import AppKit
import ApplicationServices
import SwiftUI
import UniBarCore

/// One icon that an app put in the top bar.
struct TrayIcon: Sendable, Identifiable, Equatable {
    var id: String          // bundle identifier plus position, for example "com.example.app#0"
    var pid: pid_t
    var symbol: String?     // for macOS's own controls; apps show their own icon
    var text: String        // "CPU 66°  GPU 41°", or empty when the app shows only a picture
    var label: String
    var isOn: Bool
    var isButton: Bool      // the app's own button, not only its place in the bar
    var hasState = false    // a switch that is on or off, not only a button
    var pillOwner: String?  // one of macOS's own live pills: the bundle identifier of the app it belongs to
    var valueNode: AXNode?  // where a pill keeps its number
    var frame: CGRect
    var node: AXNode
}

extension AXClient {
    /// Every icon of the top bar. Since macOS 27 one process, MenuBarAgent, draws them all and keeps one group for each,
    /// with the owning app inside. The apps themselves no longer list their icons.
    func trayIcons(agent: pid_t) -> [TrayIcon] {
        // There is one strip for each desktop, and only one of them holds the apps' real buttons, with their live text.
        var best: [String: TrayIcon] = [:], order: [String] = []
        for strip in children(app(agent)) where text(strip, kAXRoleAttribute) == kAXWindowRole {
            for icon in icons(in: strip, agent: agent) {
                if best[icon.id] == nil { order.append(icon.id) }
                if best[icon.id] == nil || icon.isButton { best[icon.id] = icon }
            }
        }
        return order.compactMap { best[$0] }.sorted { $0.frame.minX < $1.frame.minX }
    }

    /// Where the icons stand in one strip. Every desktop has its own, and the same icon can have another place there.
    func places(agent: pid_t, strip: CGWindowID) -> [String: CGRect] {
        guard let window = children(app(agent)).first(where: { PrivateCalls.windowID(of: $0.element) == strip }) else { return [:] }
        return Dictionary(icons(in: window, agent: agent).map { ($0.id, $0.frame) }) { first, _ in first }
    }

    private func icons(in strip: AXNode, agent: pid_t) -> [TrayIcon] {
        var counts: [String: Int] = [:]
        return children(strip).compactMap { group in
            guard let frame = frame(group), frame.width > 1, let inner = children(group).first else { return nil }
            if let owner = text(group, kAXIdentifierAttribute).flatMap(LivePill.owner) {
                let number = staticText(in: group), symbols = [LivePill.media: "waveform", LivePill.appControl: "square.stack.3d.up.fill"]
                return TrayIcon(id: "pill:\(owner)", pid: agent, symbol: symbols[owner] ?? "timer", text: number.flatMap { text($0, kAXValueAttribute) } ?? "",
                                label: text(group, kAXDescriptionAttribute) ?? owner, isOn: false, isButton: true, pillOwner: owner, valueNode: number,
                                frame: frame, node: group)
            }
            var pid: pid_t = 0
            AXUIElementGetPid(inner.element, &pid)
            if pid != agent {
                let name = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? text(inner, kAXTitleAttribute) ?? "app"
                if name == "com.apple.TextInputMenuAgent" { return nil }       // UniBar has its own language button
                counts[name, default: 0] += 1
                let isButton = text(inner, kAXRoleAttribute) != kAXApplicationRole
                return TrayIcon(id: "\(name)#\(counts[name, default: 1] - 1)", pid: pid, symbol: nil,
                                // A narrow icon has only a picture, and its title then just describes that picture.
                                text: isButton && frame.width >= 60 ? text(inner, kAXTitleAttribute) ?? "" : "", label: text(inner, kAXDescriptionAttribute) ?? "",
                                isOn: false, isButton: isButton, frame: frame, node: isButton ? inner : group)
            }
            // One of macOS's own controls that the user added, such as Stage Manager.
            guard let control = children(inner).first, let id = text(control, kAXIdentifierAttribute), !id.hasPrefix("com.apple.menuextra.") else { return nil }
            let name = id.split(separator: ":").dropLast().last.map(String.init) ?? id
            let value = number(control, kAXValueAttribute)
            return TrayIcon(id: name, pid: agent, symbol: Self.symbol(name), text: "", label: text(control, kAXDescriptionAttribute) ?? "",
                            isOn: value == 1, isButton: true, hasState: value != nil, frame: frame, node: control)
        }
    }

    /// The pill in the top bar of the desktop in use. Every desktop has its own top bar with its own pills, and a pill opens its
    /// panel on its own desktop, so pressing any other one shows nothing.
    func pill(of owner: String, agent: pid_t, strip: CGWindowID?) -> AXNode? {
        let root = app(agent), bars = children(root).filter { text($0, kAXRoleAttribute) == kAXWindowRole }
        let current = bars.filter { strip != nil && PrivateCalls.windowID(of: $0.element) == strip }
        // Only this one. The same pill in another bar would open its panel on another desktop.
        for bar in strip == nil ? bars : current {
            if let pill = children(bar).first(where: { text($0, kAXIdentifierAttribute).flatMap(LivePill.owner) == owner }) { return pill }
        }
        return nil
    }

    private func staticText(in node: AXNode, depth: Int = 0) -> AXNode? {
        if text(node, kAXRoleAttribute) == kAXStaticTextRole { return node }
        guard depth < 3 else { return nil }
        for child in children(node) { if let found = staticText(in: child, depth: depth + 1) { return found } }
        return nil
    }

    func hasRecordingPill(agent: pid_t) -> Bool {
        guard let bar = child(app(agent), kAXExtrasMenuBarAttribute) else { return false }
        return children(bar).contains { text($0, kAXIdentifierAttribute)?.hasPrefix("av-module-pill") == true }
    }

    /// How many things stand in the top bar now. Another number means that something has come or gone.
    func iconCount(agent: pid_t) -> Int {
        children(app(agent)).reduce(0) { $0 + ((copy($1, kAXChildrenAttribute) as? [AXUIElement])?.count ?? 0) }
    }

    /// Only what changes while the icons stay the same. Nil when one of them is gone, so everything has to be read again.
    func refreshed(_ icons: [TrayIcon]) -> [TrayIcon]? {
        var icons = icons
        for i in icons.indices {
            if icons[i].pillOwner != nil {
                guard let place = frame(icons[i].node), place.width > 1 else { return nil }
                icons[i].frame = place
                if let number = icons[i].valueNode { icons[i].text = text(number, kAXValueAttribute) ?? icons[i].text }
            } else if icons[i].symbol != nil || icons[i].hasState {
                let name = icons[i].id.lowercased()
                if name.contains("stagemanager") || name.contains("dock.autohide") { continue }
                if let value = number(icons[i].node, kAXValueAttribute) {
                    icons[i].hasState = true
                    icons[i].isOn = value == 1
                } else if icons[i].hasState { return nil }
            } else if !icons[i].text.isEmpty {
                guard let title = text(icons[i].node, kAXTitleAttribute), !title.isEmpty else { return nil }
                icons[i].text = title
            }
        }
        return icons.isEmpty ? nil : icons
    }

    private static func symbol(_ name: String) -> String {
        let known = ["dock.autohide": "dock.arrow.down.rectangle", "stagemanager": "squares.leading.rectangle", "record": "rectangle.dashed.badge.record",
                     "screenshot": "camera.viewfinder", "darkmode": "circle.lefthalf.filled", "focus": "moon", "timer": "timer", "shortcut": "square.2.layers.3d"]
        return known.first { name.localizedCaseInsensitiveContains($0.key) }?.value ?? "switch.2"
    }
}

/// Keeps the list of icons up to date by itself, also for apps installed later.
@MainActor @Observable final class TrayScanner {
    private(set) var icons: [TrayIcon] = []
    private(set) var pictures: [String: NSImage] = [:]
    let opener: TrayOpener
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private var observation: NSKeyValueObservation?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var looks: Task<Void, Never>?

    /// Pictures and names by process, because macOS makes them anew each time it is asked.
    @ObservationIgnored private var names: [pid_t: String] = [:]
    @ObservationIgnored private var fullLookAt = Date.distantPast
    @ObservationIgnored private var lastCount = 0
    @ObservationIgnored private var slots = PillSlots()
    @ObservationIgnored private var taken: [String: IconCamera.Picture] = [:]
    @ObservationIgnored private var clock = PictureClock()

    init(settings: SettingsStore) {
        self.settings = settings
        opener = TrayOpener()
    }

    func start() {
        opener.isOn = true
        // didLaunchApplicationNotification does not report menu bar apps, so watch the list itself.
        observation = NSWorkspace.shared.observe(\.runningApplications, options: [.initial]) { [weak self] _, _ in
            Task { @MainActor in self?.lookSoon() }
        }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                for _ in 0..<5 {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    await self?.refreshSwitches()
                }
                await self?.look()
                await self?.takePictures()
            }
        }
    }

    func stop() {
        opener.isOn = false
        observation = nil
        loop?.cancel()
        looks?.cancel()
    }

    /// Only read controls between full scans. A changed switch invalidates its old picture.
    func refreshSwitches() async {
        MacSwitch.shared.refresh()
        let controls = icons.filter { $0.symbol != nil && $0.pillOwner == nil }
        guard !controls.isEmpty else { return }
        guard let fresh = await AXClient.shared.refreshed(controls) else {
            fullLookAt = .distantPast
            if publish(icons) { await takePictures() }
            return
        }
        var updated = icons
        for control in fresh {
            guard let index = updated.firstIndex(where: { $0.node == control.node }) else { continue }
            updated[index].isOn = control.isOn
            updated[index].hasState = control.hasState
        }
        if publish(updated) { await takePictures() }
    }

    @discardableResult private func publish(_ scanned: [TrayIcon]) -> Bool {
        var next = scanned
        for i in next.indices where next[i].symbol != nil {
            let name = next[i].id.lowercased()
            if name.contains("stagemanager") {
                next[i].isOn = MacSwitch.shared.stageManager
                next[i].hasState = true
            } else if name.contains("dock.autohide") {
                next[i].isOn = MacSwitch.shared.dockHides
                next[i].hasState = true
            }
        }
        guard next != icons else { return false }
        var changed = false
        for item in next where item.symbol != nil {
            guard let old = icons.first(where: { $0.id == item.id }), old.isOn != item.isOn || old.node != item.node else { continue }
            taken[item.id] = nil
            pictures[item.id] = nil
            changed = true
        }
        if changed { clock.again() }
        icons = next
        return changed
    }

    /// Some apps add their icon a while after they open.
    func lookSoon() {
        looks?.cancel()
        looks = Task {
            // After the first look, counting is enough: everything is read again only when something has come or gone.
            for delay in [0.2, 1, 3, 8] {
                try? await Task.sleep(for: .seconds(delay))
                if Task.isCancelled { return }
                await look(everything: delay < 1)
                await takePictures()
            }
        }
    }

    /// Every five seconds only the live texts and switches are read. Everything is read twice a minute, and when an icon is gone.
    private func look(everything: Bool = false) async {
        guard Permission.isGiven else { return }
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first else { return }
        let count = await AXClient.shared.iconCount(agent: agent.processIdentifier)
        if !everything, count == lastCount, fullLookAt.timeIntervalSinceNow > -30, let new = await AXClient.shared.refreshed(icons) {
            if new.map(\.id) == icons.map(\.id) { publish(new) }
            return
        }
        lastCount = count
        let found = await AXClient.shared.trayIcons(agent: agent.processIdentifier).filter { $0.pid != ProcessInfo.processInfo.processIdentifier }
        // A strip that is being rebuilt can lose the text for a moment. The last known text is better than none.
        var new = found.map { icon in
            var icon = icon
            if !icon.isButton, let old = icons.first(where: { $0.id == icon.id && $0.pid == icon.pid }), old.isButton { icon = old }
            return icon
        }
        guard !new.isEmpty else { return }
        // Each pill has one fixed place. One that macOS has only pushed out of its full bar stays, with its last look.
        let isRecording = await AXClient.shared.hasRecordingPill(agent: agent.processIdentifier)
        let known = Dictionary((icons + new).compactMap { icon in icon.pillOwner.map { ($0, icon) } }) { $1 }
        let order = slots.update(new.compactMap(\.pillOwner), isRecording: isRecording)
        new = order.compactMap { known[$0] } + new.filter { $0.pillOwner == nil }
        fullLookAt = .now
        publish(new)
        let pids = Set(new.map(\.pid))
        names = names.filter { pids.contains($0.key) }
    }

    /// The icons as they are in the menu bar of macOS. macOS shows its purple dot when they are taken. An icon with a text needs none.
    private func takePictures() async {
        guard settings.value.trayPictures, CoverCamera.isAllowed else { if !pictures.isEmpty { (pictures, taken) = ([:], [:]) }; return }
        let wanted = icons.filter { $0.pillOwner == nil && $0.text.isEmpty && $0.frame.width > 4 }
        // An icon whose menu is open has a shade behind it.
        guard !wanted.isEmpty, opener.openID == nil, !BarLock.shared.isLocked, clock.isDue(wanted) else { return }
        guard let new = await IconCamera.take(wanted) else { clock.again(); return }
        guard wanted == icons.filter({ $0.pillOwner == nil && $0.text.isEmpty && $0.frame.width > 4 }) else { clock.again(); return }
        let ids = Set(wanted.map(\.id)), before = taken
        taken = taken.filter { ids.contains($0.key) }.merging(new.filter { $0.value.kind != .unusable }) { $1 }
        guard taken != before else { return }
        withAnimation(.bar) { pictures = taken.mapValues(\.shown) }
    }

    /// macOS's own live pills, from left to right as in the top bar.
    var pills: [TrayIcon] { icons.filter { $0.pillOwner.map(settings.value.shows) ?? false } }
    var mediaPill: TrayIcon? { icons.first { $0.pillOwner == LivePill.media } }

    /// The user's order. New icons come first, so they are noticed.
    var ordered: [TrayIcon] {
        let order = settings.value.trayOrder
        return icons.filter { $0.pillOwner == nil }.sorted { a, b in
            let i = order.firstIndex(of: a.id) ?? -1, j = order.firstIndex(of: b.id) ?? -1
            return i == j ? a.frame.minX < b.frame.minX : i < j
        }
    }
    var visible: [TrayIcon] { ordered.filter { !settings.value.trayHidden.contains($0.id) } }
    var hidden: [TrayIcon] { ordered.filter { settings.value.trayHidden.contains($0.id) } }

    func move(_ id: String, by steps: Int) {
        var ids = visible.map(\.id)
        guard let from = ids.firstIndex(of: id) else { return }
        ids.remove(at: from)
        ids.insert(id, at: min(max(from + steps, 0), ids.count))
        withAnimation(.bar) { saveOrder(ids + hidden.map(\.id)) }
    }

    /// The first icons stand in the bar, so this one becomes the first. When the user wants none there, one place is made.
    func bringForward(_ id: String) {
        settings.value.trayHidden.removeAll { $0 == id }
        if settings.value.trayCount < 1 { settings.value.trayCount = 1 }
        saveOrder(IconPlaces.bringForward(id, in: ordered.map(\.id)))
    }

    /// Icons of apps that are not running keep their place.
    func saveOrder(_ ids: [String]) {
        var rest = ids[...]
        let present = Set(ids)
        let old = settings.value.trayOrder.compactMap { present.contains($0) ? rest.popFirst() : $0 }
        settings.value.trayOrder = old + rest
    }

    func icon(_ tray: TrayIcon) -> NSImage? { tray.symbol != nil ? nil : AppFaces.face(tray.pid).icon }
    func name(_ tray: TrayIcon) -> String { tray.symbol != nil ? tray.label : names[tray.pid] ?? name(of: tray) }
    private func name(of tray: TrayIcon) -> String {
        guard let name = NSRunningApplication(processIdentifier: tray.pid)?.localizedName else { return tray.label }
        names[tray.pid] = name
        return name
    }

    // MARK: Opening

    func open(_ icon: TrayIcon, _ click: TrayOpener.Click = .normal, from anchor: Anchor) {
        HoverLabel.shared.hide()
        clock.again()
        if icon.pillOwner != nil { opener.open(icon, click, from: anchor); return }         // at once, so clicks stay in order
        Task {
            let icon = await fresh(icon)
            if icon.symbol == nil { opener.open(icon, click, from: anchor); return }
            await MacSwitch.shared.flip(icon.id, icon: icon)
            await look(everything: true)
            clock.again()
            await takePictures()
        }
    }

    /// The icon's own menu. `otherwise` runs when the app shows nothing for a right click.
    func openRightClickMenu(_ icon: TrayIcon, from anchor: Anchor, otherwise: @escaping @MainActor () -> Void) {
        opener.nothingOpened = { [weak opener] id in
            opener?.nothingOpened = nil
            if id == icon.id { otherwise() }
        }
        open(icon, .right, from: anchor)
    }

    /// Icons slide when others come, go or change their text, so its place is read again right before the click.
    private func fresh(_ icon: TrayIcon) async -> TrayIcon {
        if let frame = await AXClient.shared.frame(icon.node), frame.width > 1 {
            var icon = icon
            icon.frame = frame
            return icon
        }
        await look(everything: true)
        return icons.first { $0.id == icon.id } ?? icon
    }
}
