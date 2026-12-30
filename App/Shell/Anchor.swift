import AppKit
import SwiftUI
import UniBarCore

/// Knows where a button is on the screen, so menus and popovers can open above it.
@MainActor class Anchor {
    weak var view: NSView?
    /// Always the newest actions, also for the keyboard.
    var actions = ItemActions()
    /// Its name and state, for VoiceOver while the keyboard walks along the bar.
    var spoken = ""
    private var whole: NSRect {
        guard let view, let window = view.window else { return .zero }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }
    var frame: NSRect { view is CatcherView ? whole.insetBy(dx: 0, dy: CatcherView.reach) : whole }
    /// Where the pointer counts as being on it. This goes down to the edge of the screen, because that is where people push the pointer.
    var touchFrame: NSRect {
        guard let bottom = view?.window?.frame.minY else { return .zero }
        let whole = whole
        return NSRect(x: whole.minX, y: bottom, width: whole.width, height: max(0, whole.maxY - bottom))
    }
    var screen: NSScreen? { view?.window?.screen }
    /// The top of the visible bar in screen coordinates.
    var barTop: CGFloat { view?.window?.frame.maxY ?? 0 }
}

/// A place on the bar that stays when its button goes.
final class FixedAnchor: Anchor {
    private let place: NSRect, display: NSScreen?, top: CGFloat
    init(frame: NSRect, like anchor: Anchor) {
        (place, display, top) = (frame, anchor.screen, anchor.barTop)
    }
    override var frame: NSRect { place }
    override var screen: NSScreen? { display }
    override var barTop: CGFloat { top }
}

/// What the user can do with one item of the bar.
@MainActor struct ItemActions {
    var press: ((Anchor) -> Void)?          // on mouse down, for menus
    var click: ((Anchor) -> Void)?          // on mouse up
    var secondary: ((Anchor) -> Void)?      // right click: always a menu
    var options: ((Anchor) -> Void)?        // Option-right click, where the right click belongs to another app
    var scroll: ((CGFloat, Anchor) -> Void)?
    var adjust: ((Bool) -> Void)?           // louder or quieter, for VoiceOver
    var hover: ((Bool, Anchor) -> Void)?
    var into: DropTarget?                   // a folder: files go into it, and `drop` gets only what it does not take
    var accepts: (([URL]) -> Bool)?         // without it, `drop` takes everything
    var drop: (([URL]) -> Bool)?
    var dropHover: (() -> Void)?            // files held over the item for a moment
    var dragged: ((ItemDrag) -> Void)?
    var draggedOut: (() -> Void)?           // released well above the bar, after "Remove" has shown
}

/// A place that files can be moved or copied to. `true` means that they are copied.
@MainActor struct DropTarget {
    let takes: ([URL]) -> Bool
    /// Files from another disk are always copied.
    let copies: ([URL]) -> Bool
    let hint: (Bool) -> String
    let drop: ([URL], Bool, Anchor) -> Void
}

/// Every item that is on a bar now, for the keyboard.
@MainActor @Observable final class ItemRegistry {
    static let shared = ItemRegistry()
    struct Entry { let anchor: Anchor }
    @ObservationIgnored var entries: [String: Entry] = [:]
    var focused: String?

    func ordered(on window: NSWindow?) -> [String] {
        entries.filter { $0.value.anchor.view?.window === window && window != nil }
            .sorted { $0.value.anchor.frame.minX < $1.value.anchor.frame.minX }.map(\.key)
    }
}

/// Receives the pointer for one item, from the upper to the lower edge of the bar.
struct Catcher: View {
    let anchor: Anchor
    let actions: ItemActions
    @Binding var isHovered: Bool
    @Binding var isPressed: Bool
    /// True while files are held over the item that it can take.
    var isDropTarget = Binding.constant(false)

    var body: some View {
        CatcherHost(anchor: anchor, actions: actions, isHovered: $isHovered, isPressed: $isPressed, isDropTarget: isDropTarget)
            .padding(.vertical, -CatcherView.reach)
    }
}

/// AppKit is used because SwiftUI cannot tell mouse down, right click and scroll apart.
private struct CatcherHost: NSViewRepresentable {
    let anchor: Anchor
    let actions: ItemActions
    @Binding var isHovered: Bool
    @Binding var isPressed: Bool
    var isDropTarget: Binding<Bool>

    func makeNSView(context: Context) -> CatcherView { let v = CatcherView(); anchor.view = v; return v }
    func updateNSView(_ view: CatcherView, context: Context) {
        anchor.view = view
        anchor.actions = actions
        view.anchor = anchor
        view.actions = actions
        view.setHovered = { isHovered = $0 }
        view.setPressed = { isPressed = $0 }
        view.setDropTarget = { isDropTarget.wrappedValue = $0 }
        if actions.drop != nil { view.registerForDraggedTypes([.fileURL]) } else { view.unregisterDraggedTypes() }
    }
}

final class CatcherView: NSView {
    /// Items leave this many points free above and below. The pointer counts there too.
    static let reach: CGFloat = 4
    /// The number of the last mouse press on the bar. A popover that this very press has closed must not open again.
    private(set) static var lastPress = -1

    var anchor = Anchor()
    var actions = ItemActions()
    var setHovered: (Bool) -> Void = { _ in }
    var setPressed: (Bool) -> Void = { _ in }
    var setDropTarget: (Bool) -> Void = { _ in }
    private var start: NSPoint?
    private var isDragging = false
    /// The pointer is well above the bar, and has been there long enough to remove the item.
    private var isAway = false
    private var removes = false
    private var leaving: Task<Void, Never>?
    private func isInside(_ event: NSEvent) -> Bool {
        guard let window, event.window === window else { return false }
        var point = event.locationInWindow
        if let bar = window.contentView as? BarContainerView {
            guard let projected = bar.geometry.itemPoint(point) else { return false }
            point = projected
        }
        return anchor.frame.insetBy(dx: -4, dy: -12).contains(window.convertPoint(toScreen: point))
    }
    private var holdTask: Task<Void, Never>?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
        super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) {
        if (window as? BarPanel)?.isTucked == true { return }
        hover(true)
    }
    override func mouseExited(with event: NSEvent) { hover(false) }
    private var isInside = false
    /// The bar itself has come or gone under a resting pointer, and macOS tells nothing then. What is known already is not told twice,
    /// or a preview would open after the click that was meant to stop it.
    func refreshHover(_ inside: Bool) { if inside != isInside { hover(inside) } }
    private func hover(_ inside: Bool) {
        isInside = inside
        setHovered(inside)
        actions.hover?(inside, anchor)
    }

    override func mouseDown(with event: NSEvent) {
        Self.lastPress = event.eventNumber
        HoverLabel.shared.hide()
        if let press = actions.press { press(anchor); return }
        start = NSEvent.mouseLocation
        isDragging = false
        setPressed(true)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        if !isDragging { setPressed(isInside(event)) }
        guard let dragged = actions.dragged else { return }
        let dx = NSEvent.mouseLocation.x - start.x, dy = NSEvent.mouseLocation.y - start.y
        if !isDragging && hypot(dx, dy) < 5 { return }
        let isFirst = !isDragging
        if isFirst {
            isDragging = true
            setPressed(false)
            BarLock.shared.dragging = true
            DockLens.shared.stop()
            HoverLabel.shared.hide()
        }
        setAway(NSEvent.mouseLocation.y > anchor.barTop + 50)
        dragged(ItemDrag(phase: isFirst ? .began : .moved, distance: dx, removes: removes))
    }

    /// Half a second above the bar is enough, and the label says so before anything is lost. The pointer can rest meanwhile.
    private func setAway(_ now: Bool) {
        guard now != isAway, actions.draggedOut != nil else { return }
        isAway = now
        leaving?.cancel()
        removes = false
        guard now else { return }
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self, isDragging, let start else { return }
            removes = true
            actions.dragged?(ItemDrag(phase: .moved, distance: NSEvent.mouseLocation.x - start.x, removes: true))
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // A removed item cannot receive the mouse-up that normally unlocks auto-hide.
        guard window == nil, isDragging else { return }
        leaving?.cancel()
        start = nil
        isDragging = false
        isAway = false
        removes = false
        let cancel = actions.dragged
        Task { @MainActor in
            BarLock.shared.dragging = false
            cancel?(ItemDrag(phase: .cancelled, distance: 0))
        }
    }

    override func mouseUp(with event: NSEvent) {
        setPressed(false)
        guard let start else { return }
        self.start = nil
        guard isDragging else { if isInside(event) { actions.click?(anchor) }; return }
        let (wasAway, wasRemoved) = (isAway, removes)
        setAway(false)
        isDragging = false
        BarLock.shared.dragging = false
        // Let go above the bar before "Remove" showed: the user changed their mind, so nothing happens.
        actions.dragged?(ItemDrag(phase: wasAway ? .cancelled : .ended, distance: NSEvent.mouseLocation.x - start.x))
        if wasRemoved { actions.draggedOut?() }
    }
    override func rightMouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.option), let options = actions.options { options(anchor) } else if let secondary = actions.secondary {
            secondary(anchor)
        } else { super.rightMouseDown(with: event) }
    }
    override func scrollWheel(with event: NSEvent) {
        if let scroll = actions.scroll { scroll(event.scrollingDeltaY, anchor) } else { super.scrollWheel(with: event) }
    }

    private func urls(_ info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
    /// Nil when the files are not for the folder under the pointer. The Option key, or an app that only gives copies, makes a copy.
    private func move(_ sender: NSDraggingInfo) -> Move? {
        guard let target = actions.into else { return nil }
        // macOS asks again for every movement of the pointer, and the answer only changes with the drag or its keys.
        let mask = sender.draggingSourceOperationMask, number = sender.draggingSequenceNumber
        if let lastMove, lastMove.number == number, lastMove.mask == mask { return lastMove.move }
        let files = urls(sender)
        let givesCopies = mask.isDisjoint(with: [.move, .generic])
        let move = files.isEmpty || !target.takes(files) ? nil : Move(target: target, files: files, copies: givesCopies || target.copies(files))
        lastMove = (number, mask, move)
        return move
    }
    private struct Move { let target: DropTarget; let files: [URL]; let copies: Bool }
    private var lastMove: (number: Int, mask: NSDragOperation, move: Move?)?
    private func show(_ move: Move, _ mask: NSDragOperation) -> NSDragOperation {
        HoverLabel.shared.show(move.target.hint(move.copies), for: Self.dropLabel, at: NSPoint(x: anchor.frame.midX, y: anchor.barTop + HoverLabel.gap),
                               isDragging: true)
        return move.copies && mask.contains(.copy) ? .copy : mask.contains(.generic) ? .generic : .move
    }
    private static let dropLabel = "drop"
    /// The Option key can be pressed while the files are held over the folder.
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let move = move(sender) { return show(move, sender.draggingSourceOperationMask) }
        return actions.accepts.map { $0(urls(sender)) } ?? true ? .generic : []
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let move = move(sender) {
            setHovered(true)
            setDropTarget(true)
            return show(move, sender.draggingSourceOperationMask)
        }
        if let accepts = actions.accepts, !accepts(urls(sender)) { return [] }
        setHovered(true)
        setDropTarget(true)
        holdTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { self?.actions.dropHover?() }
        }
        return .generic
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        setHovered(false)
        setDropTarget(false)
        holdTask?.cancel()
        HoverLabel.shared.hide(Self.dropLabel)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        draggingExited(sender)
        if let move = move(sender) { move.target.drop(move.files, move.copies, anchor); return true }
        return actions.drop?(urls(sender)) ?? false
    }
}

/// While something is open or being dragged, the bar keeps its layout.
@MainActor @Observable final class BarLock {
    static let shared = BarLock()
    var menuOpen = false
    var popoverOpen = false
    var dragging = false
    /// The button whose menu or popover is open. It stays marked for that time.
    var openItem: ObjectIdentifier?
    var isLocked: Bool { menuOpen || popoverOpen || dragging }
}

/// One item of the bar: hover, pressed, open, active and keyboard-focus looks are the same everywhere.
struct BarItem<Content: View>: View {
    let id: String
    let label: String
    var value = ""
    var isActive = false
    var showsDot = false
    /// The small marks of the desktops show by themselves what is going on.
    var hasShade = true
    /// The name above the bar while the pointer rests on the item. The Dock's own icons get theirs from `DockLens`.
    var hint = ""
    /// The lens draws this item now, so it is only here for clicks.
    var isGhost = false
    var marksHover = true
    /// Apps have a higher shape than everything else.
    var isTall = false
    let width: CGFloat
    let height: CGFloat
    let actions: ItemActions
    @ViewBuilder let content: Content
    @State private var anchor = Anchor()
    @State private var isHovered = false
    @State private var isPressed = false
    @State private var isDropTarget = false
    @Environment(\.metrics) private var metrics

    private var state: ItemState {
        if isPressed || BarLock.shared.openItem == ObjectIdentifier(anchor) { return .open }
        // An app in front is lifted out of the sheet. A small icon that is on looks like an open one.
        if isActive { return isTall ? .front : .open }
        return isHovered && marksHover || isDropTarget ? .hover : .rest
    }

    var body: some View {
        let isFocused = ItemRegistry.shared.focused == id, isDragged = BarDrag.shared.id == id
        content
            .scaleEffect(isPressed ? 0.92 : 1)
            .animation(.press, value: isPressed)
            .frame(width: width, height: height)
            .background { if hasShade { ItemShade(state: state, isApp: isTall).animation(.hover, value: state) } }
            .overlay(alignment: .bottom) {
                if showsDot {
                    Circle().fill(.primary.opacity(0.5)).frame(width: Metrics.dot, height: Metrics.dot).padding(.bottom, metrics.dotBottom).transition(.opacity)
                }
            }
            .opacity(isGhost ? 0 : 1)
            .overlay { if isFocused { FocusRing(isApp: isTall) } }
            .overlay { Catcher(anchor: anchor, actions: actions, isHovered: $isHovered, isPressed: $isPressed, isDropTarget: $isDropTarget) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { (actions.click ?? actions.press)?(anchor) }
            .modifier(MoreActions(anchor: anchor, actions: actions))
            .onChange(of: isHovered) { _, inside in if !hint.isEmpty { name(inside) } }
            .onChange(of: hint) { if isHovered, !hint.isEmpty { name(true, after: 0) } }       // a level that changes under the pointer
            .onChange(of: isFocused) { _, now in name(now, hint.isEmpty ? label : hint, after: 0) }
            .onChange(of: isPressed) { _, now in DockLens.shared.press(id, now) }
            .onChange(of: "\(label), \(value)", initial: true) { _, text in anchor.spoken = value.isEmpty ? label : text }
            .onAppear { ItemRegistry.shared.entries[id] = .init(anchor: anchor) }
            .onDisappear {
                if ItemRegistry.shared.entries[id]?.anchor === anchor { ItemRegistry.shared.entries[id] = nil }
                HoverLabel.shared.hide(id)
            }
            .offset(x: BarDrag.shared.offset(of: id))
            .opacity(isDragged && BarDrag.shared.removes ? 0.4 : 1)
            .zIndex(isDragged ? 1 : 0)
    }

    private func name(_ inside: Bool, _ text: String? = nil, after delay: Int = 450) {
        guard inside else { HoverLabel.shared.hide(id); return }
        HoverLabel.shared.show(text ?? hint, for: id, at: NSPoint(x: anchor.frame.midX, y: anchor.barTop + HoverLabel.gap), after: delay)
    }
}

/// What VoiceOver can do besides pressing: open the menu of a right click, and change a level.
private struct MoreActions: ViewModifier {
    let anchor: Anchor
    let actions: ItemActions

    func body(content: Content) -> some View {
        if let adjust = actions.adjust {
            menu(content).accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: adjust(true)
                case .decrement: adjust(false)
                @unknown default: break
                }
            }
        } else { menu(content) }
    }
    @ViewBuilder private func menu(_ content: Content) -> some View {
        if let secondary = actions.options ?? actions.secondary { content.accessibilityAction(named: "Show Menu") { secondary(anchor) } } else { content }
    }
}
