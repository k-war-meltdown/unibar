import AppKit
import SwiftUI
import UniBarCore

/// The one kind of popover UniBar has. It opens upward from the bar, and only one is open at a time.
@MainActor @Observable final class PopoverCenter {
    static let shared = PopoverCenter()
    private(set) var openID: String?
    @ObservationIgnored private var panel: BarPanel?
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    /// The popover that a mouse press has closed, and the number of that press.
    @ObservationIgnored private var closedBy: (id: String, press: Int)?
    /// Set while a button of the bar is pressed with the keyboard. What opens then gets the keyboard, too.
    @ObservationIgnored var isByKeyboard = false
    /// What Escape does first, for example closing a preview. Returns true when that was all.
    @ObservationIgnored var onEscape: (() -> Bool)?
    /// Escape for popovers that leave the keyboard with the user's app. It is taken only while one is open.
    @ObservationIgnored private lazy var escape = HotKey(id: 20) { [weak self] in self?.escapePressed() }
    @ObservationIgnored private(set) var frame = NSRect.zero
    /// The size the content really needs, as it last reported it.
    @ObservationIgnored private var told: (id: String, size: CGSize)?
    @ObservationIgnored private var centerY: CGFloat?

    /// Opens the popover, or closes it when the same button is pressed again.
    func toggle(_ id: String, from anchor: Anchor, keyboard: Bool = false, @ViewBuilder content: () -> some View) {
        // The press on this very button has closed it already, however long the button was held.
        let justClosed = !isByKeyboard && closedBy.map { $0.id == id && $0.press == CatcherView.lastPress } == true
        if openID == id || justClosed { close(); closedBy = nil; return }
        show(id, from: anchor, keyboard: keyboard, takesEscape: true, content: content)
    }

    /// `takesEscape` is for what the user has opened. Notes that come by themselves leave the key alone.
    func show(_ id: String, from anchor: Anchor, keyboard: Bool = false, takesEscape: Bool = false, @ViewBuilder content: () -> some View) {
        // From one hovered icon to the next, the same popover slides over instead of closing and opening.
        let glides = panel != nil && openID?.hasPrefix(Self.hover) == true && id.hasPrefix(Self.hover)
        if !glides { close() }
        told = nil
        centerY = nil
        if !id.hasPrefix(Self.hover) { PillPanel.shared.hideIfOpen("a popover opened") }
        guard let screen = anchor.screen else { return }
        let bottom = anchor.barTop + 8 + DockLens.shared.overhang(over: anchor)
        let host = NSHostingView(rootView: sized(content().padding(Metrics.popoverPadding), id))
        let room = NSSize(width: screen.frame.width - 16, height: screen.frame.maxY - bottom - 32)
        var size = host.fittingSize
        size = NSSize(width: min(size.width, room.width), height: min(size.height, room.height))
        let origin = NSPoint(x: min(max(anchor.frame.midX - size.width / 2, screen.frame.minX + 8), screen.frame.maxX - 8 - size.width),
                             y: bottom)
        // From here on the panel decides. Otherwise macOS would let it grow downwards, over the bar.
        host.sizingOptions = []
        if glides { glide(to: id, host: host, frame: NSRect(origin: origin, size: size)); return }
        if isByKeyboard, !keyboard { PopoverKeys.shared.isOn = true }          // the launcher and folders have keys of their own
        open(id, host: host, frame: NSRect(origin: origin, size: size), keyboard: keyboard || isByKeyboard, rises: true)
        if takesEscape, !keyboard, !isByKeyboard { _ = escape.register(keyCode: 53, modifiers: 0) }
        if !id.hasPrefix(Self.hover) { BarLock.shared.openItem = ObjectIdentifier(anchor) }
    }

    /// Used by the window switcher, which sits in the middle of the display.
    func showCentered(_ id: String, on screen: NSScreen, keyboard: Bool = true, @ViewBuilder content: () -> some View) {
        close()
        told = nil
        centerY = screen.frame.midY
        let host = NSHostingView(rootView: sized(content().padding(Metrics.popoverPadding), id))
        let ideal = host.fittingSize
        let size = NSSize(width: min(ideal.width, screen.frame.width - 80), height: min(ideal.height, screen.frame.height - 64))
        host.sizingOptions = []
        open(id, host: host, frame: NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2,
                                           width: size.width, height: size.height), keyboard: keyboard, rises: false)
    }

    private func sized(_ content: some View, _ id: String) -> AnyView {
        AnyView(content.fixedSize(horizontal: centerY != nil, vertical: true).environment(\.metrics, AppState.shared.settings.metrics)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] in self?.grow(to: $0, id) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { BarBackdrop(settings: AppState.shared.settings.value, corner: Metrics.popoverCorner, isPopover: true) })
    }

    /// Content can get longer or shorter while it is open. The lower edge stays above the bar.
    private func grow(to size: CGSize, _ id: String) {
        told = (id, size)                 // it can come before the panel is there, so it is kept
        // SwiftUI tells this in the middle of its own layout. A window that changes its size right then makes its content grow twice as much,
        // and the upper part of the popover is cut off. So the window waits until the layout is done.
        DispatchQueue.main.async { [weak self] in self?.fit() }
    }

    private func fit() {
        guard let panel, let told, told.id == openID, told.size.height > 0, told.size.width > 0, let screen = panel.screen else { return }
        let room = centerY == nil ? screen.frame.maxY - frame.minY - 32 : screen.frame.height - 64
        let height = min(told.size.height, max(1, room))
        // Browser tabs can arrive after the hover panel has measured its first window.
        let hover = told.id.hasPrefix(Self.hover)
        let width = hover ? min(told.size.width, screen.frame.width - 16)
            : centerY == nil ? frame.width : min(told.size.width, screen.frame.width - 80)
        guard abs(height - frame.height) > 0.5 || abs(width - frame.width) > 0.5 else { return }
        frame.origin.x = frame.midX - width / 2
        if hover { frame.origin.x = min(max(frame.origin.x, screen.frame.minX + 8), screen.frame.maxX - width - 8) }
        frame.size.width = width
        frame.size.height = height
        if let centerY { frame.origin.y = centerY - height / 2 }
        panel.setFrame(frame, display: true)
    }

    static let hover = "hover-"
    private static var isStill: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func glide(to id: String, host: NSHostingView<AnyView>, frame: NSRect) {
        guard let panel, let glass = panel.contentView as? NSGlassEffectView else { return }
        glass.contentView = host
        openID = id
        self.frame = frame
        guard !Self.isStill else { panel.setFrame(frame, display: true); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = Self.soft
            panel.animator().setFrame(frame, display: true)
        }
    }

    /// Fast at first, then it settles gently.
    private static var soft: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1) }

    private func open(_ id: String, host: NSView, frame: NSRect, keyboard: Bool, rises: Bool) {
        let panel = BarPanel()
        panel.level = .popUpMenu
        panel.hasShadow = true
        panel.isMovable = false
        let glass = NSGlassEffectView()
        glass.cornerRadius = Metrics.popoverCorner
        let settings = AppState.shared.settings.value
        glass.style = settings.material == .clear ? .clear : .regular
        glass.contentView = host
        panel.contentView = glass
        let still = !rises || Self.isStill
        HoverLabel.shared.hide()
        panel.setFrame(still ? frame : frame.offsetBy(dx: 0, dy: -10), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        if keyboard { panel.makeKey() }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = still ? 0.08 : 0.2
            context.timingFunction = Self.soft
            panel.animator().alphaValue = 1
            if !still { panel.animator().setFrame(frame, display: true) }
        }, completionHandler: { [weak self, weak panel] in
            MainActor.assumeIsolated {             // the content may have changed its size in the meantime
                guard let self, let panel, self.panel === panel else { return }
                if panel.frame != self.frame { panel.setFrame(self.frame, display: true) }
                self.fit()
            }
        })
        self.panel = panel
        self.frame = frame
        openID = id
        closedBy = nil
        BarLock.shared.popoverOpen = true
        watch(panel)
        host.layoutSubtreeIfNeeded()
        fit()
    }

    private func watch(_ panel: NSPanel) {
        let downs: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: downs, handler: { [weak self, weak panel] _ in
            Task { @MainActor in if self?.panel === panel { self?.close() } }
        }) { monitors.append(monitor) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown], handler: { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 { escapePressed(); return nil }
                return PopoverKeys.shared.take(event, in: panel) ? nil : event
            }
            if event.window !== panel, event.window is BarPanel || event.window?.styleMask.contains(.titled) == true {
                let id = openID
                close()
                if let id { closedBy = (id, event.eventNumber) }
            }
            return event
        }) { monitors.append(m) }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            }))
        }
    }

    private func escapePressed() {
        if onEscape?() == true { return }
        close()
    }

    func close() {
        guard let panel, openID != nil else { return }
        monitors.forEach(NSEvent.removeMonitor)
        observers.forEach { $0.0.removeObserver($0.1) }
        monitors = []
        observers = []
        self.panel = nil
        openID = nil
        onEscape = nil
        escape.remove()
        PopoverKeys.shared.stop()
        BarLock.shared.popoverOpen = false
        BarLock.shared.openItem = nil
        // The user's app gets the keyboard back only when this panel goes. So it goes, and comes back at once without the keyboard to fade.
        if panel.isKeyWindow {
            panel.refusesKeyboard = true
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        panel.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Self.isStill ? 0.06 : 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: { MainActor.assumeIsolated { Self.remove(panel) } })
    }

    /// Without its content the panel needs no memory, and nothing in it keeps working.
    private static func remove(_ panel: NSPanel) {
        panel.orderOut(nil)
        panel.contentView = nil
    }
}

/// The arrow keys in a popover that was opened with the keyboard: every row, tile and card that does something takes part.
@MainActor @Observable final class PopoverKeys {
    static let shared = PopoverKeys()
    struct Target { weak var view: NSView?; var action: () -> Void; var adjust: ((Bool) -> Void)? }
    private(set) var chosen: UUID?
    @ObservationIgnored var isOn = false { didSet { if isOn { chooseFirst() } } }
    @ObservationIgnored var targets: [UUID: Target] = [:]
    /// Goes back to the page before.
    @ObservationIgnored var back: (() -> Void)?

    func stop() { (isOn, chosen, back, targets) = (false, nil, nil, [:]) }

    /// A new page starts at its first row.
    func pageChanged() { if isOn { chosen = nil; chooseFirst() } }
    private func chooseFirst() {
        Task {
            try? await Task.sleep(for: .milliseconds(60))        // the rows have to be there first
            if isOn, chosen == nil { choose(KeyRows.next(nil, .down, in: places)) }
        }
    }

    private var places: [(UUID, CGRect)] {
        targets.compactMap { id, target in
            guard let view = target.view, let window = view.window, window.isKeyWindow, !view.isHiddenOrHasHiddenAncestor else { return nil }
            let frame = view.convert(view.bounds, to: nil)
            return (id, CGRect(x: frame.minX, y: window.frame.height - frame.maxY, width: frame.width, height: frame.height))
        }
    }
    private func choose(_ id: UUID?) {
        guard let id else { return }
        chosen = id
        if let view = targets[id]?.view { view.scrollToVisible(view.bounds) }
    }

    /// Returns true when it used the key. A text field keeps its own keys.
    func take(_ event: NSEvent, in panel: NSPanel) -> Bool {
        guard isOn, !(panel.firstResponder is NSText) else { return false }
        let target = chosen.flatMap { targets[$0] }.flatMap { $0.view?.window === panel ? $0 : nil }
        let arrow: ArrowKey? = switch event.keyCode { case 123: .left; case 124: .right; case 125: .down; case 126: .up; default: nil }
        if let arrow {
            if let next = KeyRows.next(chosen, arrow, in: places) { choose(next); return true }
            if arrow == .left || arrow == .right, let adjust = target?.adjust { adjust(arrow == .right) } else if arrow == .left { back?() }
            return true
        }
        switch event.keyCode {
        case 36, 49, 76: target?.action(); return true
        case 48:
            choose(KeyRows.tab(chosen, backward: event.modifierFlags.contains(.shift), in: places))
            return true
        case 33 where event.modifierFlags.contains(.command): back?(); return true
        default: return false
        }
    }
}

/// The spot of a row in its window. A scrolling list can bring it into view.
private struct KeySpot: NSViewRepresentable {
    let id: UUID
    let action: () -> Void
    let adjust: ((Bool) -> Void)?
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { PopoverKeys.shared.targets[id] = .init(view: view, action: action, adjust: adjust) }
}

/// Lets the arrow keys reach something in a popover, and draws its shade.
struct KeyTarget: ViewModifier {
    var isHovered = false
    var rest = 0.0
    var isEnabled = true
    var adjust: ((Bool) -> Void)?
    let action: () -> Void
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .background { RowShade(isChosen: PopoverKeys.shared.chosen == id, isHovered: isHovered, rest: rest) }
            .background { if isEnabled { KeySpot(id: id, action: action, adjust: adjust) } }
            .onChange(of: isEnabled) { if !isEnabled { PopoverKeys.shared.targets[id] = nil } }
            .onDisappear { PopoverKeys.shared.targets[id] = nil }
    }
}

/// Title and content of a popover, the same for every one. A page that was opened from another page has a way back.
struct PopoverPage<Content: View, End: View>: View {
    let title: String
    var width = Metrics.normal
    var back: (() -> Void)?
    @ViewBuilder let content: Content
    @ViewBuilder let end: End

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Metrics.rowSide) {
                if let back {
                    Button(action: back) { Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)).frame(width: 22, height: 22).contentShape(.rect) }
                        .buttonStyle(.plain).accessibilityLabel("Back")
                }
                Text(title).font(.headline).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                end
            }
            .padding(.leading, back == nil ? Metrics.rowSide : 2).padding(.trailing, Metrics.rowSide)
            .frame(height: Metrics.rowHeight).padding(.bottom, 4)
            content
        }
        .frame(width: width, alignment: .leading)
        .onAppear { PopoverKeys.shared.back = back; PopoverKeys.shared.pageChanged() }
    }
}
extension PopoverPage where End == EmptyView {
    init(title: String, width: CGFloat = Metrics.normal, back: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, width: width, back: back, content: content) { EmptyView() }
    }
}

/// Between two groups of a popover: only space.
struct PopoverLine: View {
    var body: some View { Color.clear.frame(height: Metrics.popoverGap) }
}

/// The name of a group inside a popover.
struct PopoverHeading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, Metrics.rowSide).padding(.top, 8).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
    }
}

/// One or two lines that explain something, or say what went wrong. A problem has the normal text color.
struct PopoverNote: View {
    let text: String
    var isProblem = false
    init(_ text: String, isProblem: Bool = false) { self.text = text; self.isProblem = isProblem }
    var body: some View {
        Text(text).font(isProblem ? .callout : .subheadline).foregroundStyle(isProblem ? .primary : .secondary)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, Metrics.rowSide).padding(.vertical, 4)
    }
}

/// A button inside a popover that is not a row.
struct PopoverButton: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View {
        Button(title, action: action).padding(4).modifier(KeyTarget(action: action)).padding(.horizontal, Metrics.rowSide - 4).padding(.bottom, 4)
    }
}

/// A row that can be clicked, for lists in popovers.
struct PopoverRow<Lead: View>: View {
    let title: String
    var detail = ""
    var isSelected = false
    var isEnabled = true
    /// The row leads to another page.
    var opens = false
    /// A switch at the end of the row. Without a page behind the row, a click on the row switches it.
    var isOn: Binding<Bool>?
    var canSwitch = true
    /// Room at the end for a button of its own.
    var endSpace: CGFloat = 0
    let action: () -> Void
    @ViewBuilder let lead: Lead
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                lead.frame(width: Metrics.rowSymbol)
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                if isSelected { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)) }
                if opens { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary).accessibilityHidden(true) }
                if isOn != nil || endSpace > 0 { Color.clear.frame(width: isOn != nil ? 40 : endSpace, height: 1) }
            }
            .padding(.horizontal, Metrics.rowSide).frame(height: Metrics.rowHeight).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(!isEnabled)
        .modifier(KeyTarget(isHovered: isHovered && isEnabled, isEnabled: isEnabled, action: action))
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .overlay(alignment: .trailing) {
            if let isOn {
                Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(!canSwitch).padding(.trailing, Metrics.rowSide)
            }
        }
    }
}
extension PopoverRow where Lead == RowSymbol {
    init(_ title: String, symbol: String, detail: String = "", isSelected: Bool = false, isEnabled: Bool = true, opens: Bool = false,
         action: @escaping () -> Void) {
        self.init(title: title, detail: detail, isSelected: isSelected, isEnabled: isEnabled, opens: opens, action: action) { RowSymbol(symbol) }
    }
    /// A row that is a switch.
    init(_ title: String, symbol: String, isOn: Binding<Bool>, canSwitch: Bool = true) {
        self.init(title: title, isEnabled: canSwitch, isOn: isOn, canSwitch: canSwitch, action: { if canSwitch { isOn.wrappedValue.toggle() } }) { RowSymbol(symbol) }
    }
}

/// The symbol at the start of a row.
struct RowSymbol: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Image(systemName: name).font(.system(size: 14, weight: .medium)) }
}

/// Closes a window, a message or a preview. The same everywhere.
struct CloseButton: View {
    let label: String
    /// On a picture it needs a ground of its own.
    var isOnPicture = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Group {
                if isOnPicture {
                    Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6))
                } else { Image(systemName: "xmark.circle.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.secondary) }
            }
            .font(.system(size: 16)).frame(width: 24, height: 24).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
}

enum SettingsPage: String {
    case wifi = "com.apple.wifi-settings-extension", bluetooth = "com.apple.BluetoothSettings"
    case sound = "com.apple.Sound-Settings.extension", displays = "com.apple.Displays-Settings.extension"
    case focus = "com.apple.Focus-Settings.extension", battery = "com.apple.Battery-Settings.extension"
    case keyboard = "com.apple.Keyboard-Settings.extension", dock = "com.apple.Desktop-Settings.extension"
    case menuBar = "com.apple.ControlCenter-Settings.extension"
    case location = "com.apple.preference.security?Privacy_LocationServices"
    case screenRecording = "com.apple.preference.security?Privacy_ScreenCapture"
    case automation = "com.apple.preference.security?Privacy_Automation"
    case calendars = "com.apple.preference.security?Privacy_Calendars"
    case bluetoothAccess = "com.apple.preference.security?Privacy_Bluetooth"
    case files = "com.apple.preference.security?Privacy_FilesAndFolders", focusAccess = "com.apple.preference.security?Privacy_Focus"
    case appearance = "com.apple.Appearance-Settings.extension", dateTime = "com.apple.Date-Time-Settings.extension"
    @MainActor func open() {
        PopoverCenter.shared.close()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:" + rawValue)!)
    }
}
