import AppKit
import UniBarCore

typealias RunLine = @MainActor (AXMenuLine, [String]) -> Void

/// A real macOS menu filled with another app's commands. Choosing one runs the app's own command.
@MainActor final class MirroredMenu: NSMenu, NSMenuDelegate {
    private let source: AXNode
    private let path: [String]
    private let run: RunLine
    /// What a right click on a line does. Without it, the line runs as with any click.
    private let options: RunLine?
    private(set) var isLoaded = false
    private var isLoading = false
    /// It shows now, as a menu or as a submenu.
    private(set) var isOpen = false
    /// When one of its submenus opened or closed last. An arrow key that did that has done its work.
    private(set) static var submenuChangedAt = Date.distantPast

    init(title: String, source: AXNode, path: [String], options: RunLine? = nil, run: @escaping RunLine) {
        self.source = source
        self.options = options
        self.path = path
        self.run = run
        super.init(title: title)
        autoenablesItems = false
        delegate = self
        let waiting = NSMenuItem(title: "Loading…", action: nil, keyEquivalent: "")
        waiting.isEnabled = false
        addItem(waiting)
    }
    required init(coder: NSCoder) { fatalError("not used") }

    /// Submenus load when they open, so long lists such as History cost nothing until needed.
    func menuWillOpen(_ menu: NSMenu) {
        isOpen = true
        if supermenu != nil { Self.submenuChangedAt = .now }
        Task { await load() }
    }
    func menuDidClose(_ menu: NSMenu) {
        isOpen = false
        if supermenu != nil { Self.submenuChangedAt = .now }
    }

    /// The marked line in the last open submenu decides what an arrow key means.
    static func marked(in top: NSMenu) -> (opensSubmenu: Bool, isInSubmenu: Bool) {
        var menu = top
        while let next = menu.highlightedItem?.submenu as? MirroredMenu, next.isOpen { menu = next }
        return (menu.highlightedItem?.submenu != nil, menu !== top)
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        let all = await AXClient.shared.lines(ofMenu: source)
        let lines = MenuLines.kept(all.map(\.isSeparator)).map { all[$0] }
        removeAllItems()
        for line in lines { addItem(line.isSeparator ? .separator() : MirroredItem(line, path: path + [line.title], options: options, run: run)) }
        if lines.isEmpty {
            let source = source
            addItem(ActionItem("Open in Its Own Menu") {
                Task { if let title = await AXClient.shared.child(source, kAXParentAttribute) { _ = await AXClient.shared.press(title) } }
            })
        }
        isLoaded = true
    }
}

@MainActor final class MirroredItem: NSMenuItem {
    private let line: AXMenuLine
    private let path: [String]
    private let run: RunLine
    private let options: RunLine?
    /// macOS does not share menu pictures, so only well-known commands get Apple's symbol.
    private static let symbols = ["Find": "magnifyingglass", "AutoFill": "keyboard", "Start Dictation": "mic", "Start Dictation…": "mic",
                                  "Emoji & Symbols": "face.smiling"]

    init(_ line: AXMenuLine, path: [String], options: RunLine? = nil, run: @escaping RunLine) {
        self.line = line
        self.options = options
        self.path = path
        self.run = run
        let key = MenuShortcut.keyEquivalent(character: line.character, glyph: line.glyph) ?? ""
        super.init(title: line.title, action: #selector(choose), keyEquivalent: key)
        target = self
        var flags: NSEvent.ModifierFlags = line.modifiers & 8 == 0 ? [.command] : []
        if line.modifiers & 1 != 0 { flags.insert(.shift) }
        if line.modifiers & 2 != 0 { flags.insert(.option) }
        if line.modifiers & 4 != 0 { flags.insert(.control) }
        // The Globe key is not among the values macOS shares, so the one well-known command is named here.
        if line.modifiers & 16 != 0 || line.title == "Emoji & Symbols" { flags.insert(.function) }
        keyEquivalentModifierMask = flags
        isEnabled = line.isEnabled
        isAlternate = line.isAlternate
        if let symbol = Self.symbols[line.title] {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            preferredImageVisibility = .visible
        }
        switch line.mark {
        case nil, "": state = .off
        case "-", "–": state = .mixed
        default: state = .on
        }
        if let node = line.submenu { submenu = MirroredMenu(title: line.title, source: node, path: path, options: options, run: run) }
    }
    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func choose() { if let options, LastInput.isRightClick { options(line, path) } else { run(line, path) } }
}

/// A menu does not say how a line was chosen, so the last key and the last clicks are asked.
enum LastInput {
    private static func ago(_ type: CGEventType) -> Double { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type) }
    static var isRightClick: Bool { ago(.rightMouseUp) < min(1, ago(.leftMouseUp), ago(.keyDown)) }
    static var isKey: Bool { ago(.keyDown) < min(ago(.leftMouseUp), ago(.rightMouseUp)) }
}

/// A menu item that runs a closure.
@MainActor final class ActionItem: NSMenuItem {
    private let perform: @MainActor () -> Void
    /// Commands have no picture, as in macOS 27. `picture` is for things such as apps, and has to be asked for or macOS hides it.
    init(_ title: String, picture: NSImage? = nil, detail: String? = nil, isOn: Bool = false, isEnabled: Bool = true,
         perform: @escaping @MainActor () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(choose), keyEquivalent: "")
        target = self
        state = isOn ? .on : .off
        self.isEnabled = isEnabled
        if let detail, !detail.isEmpty { subtitle = detail }
        guard let small = picture?.copy() as? NSImage else { return }
        small.size = NSSize(width: 18, height: 18)
        image = small
        preferredImageVisibility = .visible
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func choose() { perform() }
}

extension NSMenu {
    /// A menu of UniBar's own. Empty groups leave no line behind.
    convenience init(groups: [[NSMenuItem]]) {
        self.init()
        autoenablesItems = false
        for group in groups where !group.isEmpty {
            if !items.isEmpty { addItem(.separator()) }
            group.forEach(addItem)
        }
    }
}

extension NSMenuItem {
    static func item(_ title: String, _ submenu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }
}

@MainActor enum MenuPresenter {
    /// Runs a block straight from the run loop. An open menu blocks its caller, and if that caller were a Swift task,
    /// submenus could never finish loading.
    static func onRunLoop(_ block: @escaping @MainActor () -> Void) {
        RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { block() } }
    }

    /// The menu that is open now.
    private(set) static weak var current: NSMenu?

    static func pop(_ menu: NSMenu, above anchor: Anchor, whileOpen: (() -> Void)? = nil, closed: (() -> Void)? = nil) {
        PopoverCenter.shared.close()
        PillPanel.shared.hideIfOpen("a menu opened")
        HoverLabel.shared.hide()
        onRunLoop {
            BarLock.shared.menuOpen = true
            BarLock.shared.openItem = ObjectIdentifier(anchor)
            current = menu
            var timer: Timer?
            if let whileOpen {
                nonisolated(unsafe) let whileOpen = whileOpen
                let t = Timer(timeInterval: 0.05, repeats: true) { _ in MainActor.assumeIsolated { whileOpen() } }
                RunLoop.main.add(t, forMode: .eventTracking)
                timer = t
            }
            let bottom = anchor.barTop + 3 + DockLens.shared.overhang(over: anchor)
            menu.popUp(positioning: nil, at: NSPoint(x: anchor.frame.minX, y: bottom + height(of: menu)), in: nil)
            timer?.invalidate()
            BarLock.shared.menuOpen = false
            BarLock.shared.openItem = nil
            DockLens.shared.check()
            closed?()
        }
    }

    /// macOS counts the hidden Option variants in a menu's size. With them, the menu would float above the bar.
    static func height(of menu: NSMenu) -> CGFloat {
        menu.size.height - CGFloat(menu.items.filter { $0.isAlternate && !$0.isHidden }.count) * lineHeight
    }
    private static let lineHeight: CGFloat = {
        let one = NSMenu(), two = NSMenu()
        one.addItem(withTitle: "A", action: nil, keyEquivalent: "")
        for title in ["A", "B"] { two.addItem(withTitle: title, action: nil, keyEquivalent: "") }
        return two.size.height - one.size.height
    }()

    /// A question. The button that destroys something is marked, and Return cancels.
    static func confirm(_ title: String, _ text: String, button: String, isDestructive: Bool = false, action: @escaping @MainActor () -> Void) {
        alert(title, text) { alert in
            if isDestructive {
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: button).hasDestructiveAction = true
                return .alertSecondButtonReturn
            }
            alert.addButton(withTitle: button)
            alert.addButton(withTitle: "Cancel")
            return .alertFirstButtonReturn
        } action: { action() }
    }

    /// News: something did not work. The first button helps, and there is nothing to cancel.
    static func tell(_ title: String, _ text: String, button: String, action: @escaping @MainActor () -> Void) {
        alert(title, text) { alert in
            alert.addButton(withTitle: button)
            alert.addButton(withTitle: "OK").keyEquivalent = "\u{1b}"
            return .alertFirstButtonReturn
        } action: { action() }
    }

    private static func alert(_ title: String, _ text: String, buttons: @escaping @MainActor (NSAlert) -> NSApplication.ModalResponse,
                              action: @escaping @MainActor () -> Void) {
        PopoverCenter.shared.close()
        onRunLoop {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = text
            let wanted = buttons(alert)
            NSApp.activate()
            if alert.runModal() == wanted { action() }
        }
    }
}
