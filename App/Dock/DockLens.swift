import AppKit
import Observation
import SwiftUI
import UniBarCore

/// One icon of the row, as the lens needs it. `look` changes whenever the picture has to be drawn again.
struct LensItem: Equatable {
    let id: String
    let label: String?
    let look: String
    var isActive = false
    var showsDot = false
    var isLaunching = false
    /// Open apps keep their size. They stand left of everything that grows.
    var grows = true
    let face: AnyView
    static func == (a: LensItem, b: LensItem) -> Bool {
        (a.id, a.label, a.look, a.isActive, a.showsDot) == (b.id, b.label, b.look, b.isActive, b.showsDot) && a.isLaunching == b.isLaunching && a.grows == b.grows
    }
}

/// Everything the lens knows about the row of one bar.
struct LensRow: Equatable {
    var items: [LensItem]
    var effect: HoverEffect
    var showsLabels: Bool
    var strength: Double
    var smoothness: Double
    var metrics: Metrics
    /// Free space at the ends of the row, where pushed icons can go.
    var room: CGFloat
    var isMagnified: Bool { effect == .magnify }
    var lens: Lens { Lens(most: 1.15 + strength * 0.85, reach: Double(metrics.appButton) * 2.7).fitting(room: Double(room)) }
}

/// The hover of the Dock: icons grow under the pointer and rise out of the bar. The lens draws them in its own panel,
/// which the pointer passes through, while the bar hides its own ones. Only positions change from frame to frame, so the
/// graphics chip does the work. Nothing runs while the pointer rests or is somewhere else.
@MainActor @Observable final class DockLens: NSObject {
    static let shared = DockLens()
    /// The bar whose icons the lens draws now.
    private(set) var drawing: String?

    @ObservationIgnored private var rows: [String: LensRow] = [:]
    @ObservationIgnored private var active: String?
    @ObservationIgnored private var target = 0.0          // the pointer
    @ObservationIgnored private var pointer = 0.0         // follows it
    @ObservationIgnored private var amount = 0.0
    @ObservationIgnored private var isInside = false
    @ObservationIgnored private var pressed: String?
    @ObservationIgnored private let panel = BarPanel()
    @ObservationIgnored private let canvas = NSView()
    @ObservationIgnored private var layers: [String: Layers] = [:]
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastTick = 0.0
    @ObservationIgnored private var leaving = 0
    @ObservationIgnored private var guarding: Task<Void, Never>?
    @ObservationIgnored private var labelIndex: Int?
    @ObservationIgnored private var namingBar: String?
    @ObservationIgnored private var naming: Task<Void, Never>?
    /// The try-out moves the lens without the real pointer.
    @ObservationIgnored var isHeld = false

    /// The layers of one icon. `x` glides to where the bar has the icon, and `shown` runs from 0 to 1 while it appears.
    private struct Layers {
        let glow = CALayer(), face = CALayer(), dot = CALayer()
        var look = "", x: CGFloat?, shown: CGFloat = 1
        var all: [CALayer] { [glow, face, dot] }
    }
    @ObservationIgnored private var dying: [Layers] = []
    @ObservationIgnored private var isMoving = false
    @ObservationIgnored private var hasDrawn = false
    @ObservationIgnored private var preparing: Task<Void, Never>?

    override private init() {
        super.init()
        canvas.wantsLayer = true
        panel.contentView = canvas
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 2)
    }

    // MARK: What the bar tells

    func update(_ row: LensRow?, on bar: String) {
        // A setting can change while the pointer is stationary and a name is pending.
        if namingBar == bar, let index = labelIndex, let row, row.items.indices.contains(index),
           !row.showsLabels || row.items[index].label == nil {
            HoverLabel.shared.hide(labelOwner)
        }
        rows[bar] = row
        guard active == bar else { prepareLater(bar); return }
        if row?.isMagnified != true { finish() } else { wake() }
    }

    /// Called for every movement of the pointer over a bar, also in the free strip around it.
    func moved(to point: NSPoint, on bar: String) {
        guard !BarLock.shared.menuOpen else { return }
        guard let row = rows[bar], !BarLock.shared.dragging, let extent = extent(row), extent.contains(Double(point.x)) else { left(bar); return }
        let spot = Double(point.x)
        guard row.isMagnified, spot >= growthStart(row) else {
            if active == bar, isInside { isInside = false; wake() }       // from a closed app to an open one
            label(row, at: spot, amount: 0)
            if row.showsLabels { watchName(on: bar) } else { naming?.cancel() }
            return
        }
        naming?.cancel()
        target = spot
        if active != bar {
            finish()
            active = bar
            amount = 0
        }
        if amount < 0.02 { pointer = target }
        isInside = true
        wake()
    }

    func left(_ bar: String) {
        naming?.cancel()
        guard active == bar else { if rows[bar] != nil { HoverLabel.shared.hide(labelOwner) }; return }
        isInside = false
        HoverLabel.shared.hide(labelOwner)
        wake()
    }

    func press(_ id: String, _ isPressed: Bool) {
        pressed = isPressed ? id : nil
        if active != nil { wake() }
    }

    /// Hands the row back to the bar at once, for example when an icon is dragged.
    func stop() { if active != nil { finish() } }

    /// After a menu the pointer can be anywhere.
    func check() {
        guard let active, let window = rows[active]?.items.first.flatMap(anchor)?.view?.window else { return }
        let point = NSEvent.mouseLocation
        if window.frame.contains(point) { moved(to: point, on: active) } else { left(active) }
    }

    /// How far the largest icon rises above the bar, so menus and popovers can leave room for it.
    func overhang(over anchor: Anchor) -> CGFloat {
        guard let active, let row = rows[active], row.items.contains(where: { $0.grows && self.anchor($0) === anchor }) else { return 0 }
        let icon = row.metrics.appIcon
        return max(0, anchor.frame.midY - icon / 2 + icon * CGFloat(row.lens.most) - anchor.barTop)
    }

    // MARK: Frames

    private func anchor(_ item: LensItem) -> Anchor? { ItemRegistry.shared.entries[item.id]?.anchor }

    private func extent(_ row: LensRow) -> ClosedRange<Double>? {
        guard let first = row.items.first.flatMap(anchor)?.frame, let last = row.items.last.flatMap(anchor)?.frame, last.maxX > first.minX else { return nil }
        return Double(first.minX)...Double(last.maxX)
    }

    /// Where the first icon that grows begins. Without one, the end of the row.
    private func growthStart(_ row: LensRow) -> Double {
        row.items.first(where: \.grows).flatMap(anchor).map { Double($0.frame.minX) } ?? extent(row)?.upperBound ?? 0
    }

    private func wake() {
        leaving = 0
        if link == nil {
            guard let active, let row = rows[active], prepare(row) else { return }
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            lastTick = 0
            let new = canvas.displayLink(target: self, selector: #selector(tick))
            new.add(to: .main, forMode: .common)
            link = new
            keepWatch()
        }
        link?.isPaused = false
    }

    /// The panel lies over the bar, and reaches as high as the largest icon.
    private func prepare(_ row: LensRow) -> Bool {
        guard let window = first(row)?.view?.window else { return false }
        // As wide as the bar, because the row can get longer while the lens shows it.
        var frame = window.frame.integral
        frame.size.height += (row.metrics.appIcon * CGFloat(row.lens.most) + 20).rounded()
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        return true
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let active, let row = rows[active], prepare(row) else { finish(); return }
        let step = lastTick == 0 ? 1.0 / 120 : min(max(link.targetTimestamp - lastTick, 0.001), 0.05)
        lastTick = link.targetTimestamp
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // The app under the resting pointer has just opened, so it does not react any more.
        if isInside, target < growthStart(row) { isInside = false; amount = 0 }
        // Both follow with a soft curve that does not depend on the display's speed.
        pointer += (target - pointer) * (1 - exp(-step / (still ? 0.004 : 0.004 + row.smoothness * 0.05)))
        amount += ((isInside ? 1 : 0) - amount) * (1 - exp(-step / (still ? 0.02 : 0.035 + row.smoothness * 0.08)))
        if isInside, abs(target - pointer) < 0.05, amount > 0.995 { pointer = target; amount = 1 }
        draw(row, step: step)
        if drawing != active { drawing = active }         // the bar hides its icons once these are there
        if isInside { label(row, at: target, amount: amount) }
        if !isInside, amount < 0.004, !isMoving {
            amount = 0
            // The bar shows its own icons first. The lens goes away two frames later, so nothing blinks.
            leaving += 1
            drawing = nil
            if leaving > 3 { finish() }
        } else if isInside, amount == 1, !isMoving, !row.items.contains(where: \.isLaunching) { link.isPaused = true }
    }

    private func finish() {
        link?.invalidate()
        link = nil
        guarding?.cancel()
        if drawing != nil { drawing = nil }
        active = nil
        isInside = false
        amount = 0
        leaving = 0
        hasDrawn = false
        for id in layers.keys { layers[id]?.x = nil; layers[id]?.shown = 1 }
        dying.forEach { $0.all.forEach { $0.removeFromSuperlayer() } }
        dying = []
        panel.orderOut(nil)
    }

    /// macOS sometimes does not tell that the pointer has left, for example when another app comes forward.
    private func keepWatch() {
        guarding?.cancel()
        guarding = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self, active != nil else { return }
                if isInside, !BarLock.shared.menuOpen, !isHeld { check() }
            }
        }
    }

    /// The same for a name that shows without the lens.
    private func watchName(on bar: String) {
        guard namingBar != bar || naming?.isCancelled != false else { return }
        naming?.cancel()
        namingBar = bar
        naming = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { return }
                if isHeld || BarLock.shared.menuOpen { continue }
                guard let window = rows[bar].flatMap(first)?.view?.window, window.frame.contains(NSEvent.mouseLocation) else {
                    namingBar = nil
                    HoverLabel.shared.hide(labelOwner)
                    return
                }
            }
        }
    }

    // MARK: Drawing

    /// Makes the pictures while nothing is going on, one at a time, so that the first hover does not have to wait for them.
    private func prepareLater(_ bar: String) {
        guard rows[bar]?.isMagnified == true else { return }
        preparing?.cancel()
        preparing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let row = self?.rows[bar] else { return }
            for item in row.items {
                guard !Task.isCancelled, let self, active == nil, let anchor = anchor(item), let screen = anchor.screen else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                var set = layers[item.id] ?? newLayers()
                paint(item, &set, row, anchor, scale: screen.backingScaleFactor)
                layers[item.id] = set
                CATransaction.commit()
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    private func isDark(_ anchor: Anchor) -> Bool { anchor.view?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    private func paint(_ item: LensItem, _ set: inout Layers, _ row: LensRow, _ anchor: Anchor, scale: CGFloat) {
        let isDark = isDark(anchor), look = "\(item.look)|\(isDark)|\(scale)|\(row.strength)|\(anchor.frame.size)"
        guard set.look != look else { return }
        set.look = look
        render(item, into: set.face, size: anchor.frame.size, sharpness: scale * CGFloat(1.15 + row.strength * 0.85), isDark: isDark)
    }

    private func draw(_ row: LensRow, step: Double) {
        var lens = row.lens
        lens.still = growthStart(row)
        let pointer = max(pointer, lens.still), origin = panel.frame.origin, m = row.metrics
        let isDark = first(row).map(isDark) == true, glide = CGFloat(1 - exp(-step / 0.065))
        isMoving = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        var gone = Set(layers.keys)
        for item in row.items {
            guard let anchor = anchor(item) else { continue }
            gone.remove(item.id)
            let home = anchor.frame, isNew = layers[item.id]?.x == nil && hasDrawn
            var set = layers[item.id] ?? newLayers()
            if isNew { set.shown = -0.9 }             // it waits until its neighbors have made room
            let from = set.x ?? home.minX
            set.x = abs(home.minX - from) < 0.2 ? home.minX : from + (home.minX - from) * glide
            set.shown = set.shown > 0.995 ? 1 : set.shown + (1 - set.shown) * glide
            if set.x != home.minX || set.shown < 1 { isMoving = true }
            let rest = NSRect(x: set.x ?? home.minX, y: home.minY, width: home.width, height: home.height)
            let range = Double(rest.minX)...Double(max(rest.maxX, rest.minX))
            let place = lens.place(of: range, pointer: pointer, amount: amount), size = CGFloat(lens.scale(of: range, pointer: pointer, amount: amount))
            let middle = CGFloat(place.lowerBound + place.upperBound) / 2 - origin.x, icon = m.appIcon
            paint(item, &set, row, anchor, scale: panel.backingScaleFactor)
            layers[item.id] = set
            let lift = item.isLaunching ? abs(sin(CACurrentMediaTime() * 4.5)) * 6 : 0
            // It grows from the lower edge of the icon, like in the Dock.
            set.face.anchorPoint = CGPoint(x: 0.5, y: (rest.height + 8 - icon) / 2 / (rest.height + 8))
            set.face.position = CGPoint(x: middle, y: rest.midY - icon / 2 - origin.y + lift)
            let isPressed = pressed == item.id, shown = max(0, set.shown), grown = size * (0.6 + 0.4 * shown) * (isPressed ? 0.92 : 1)
            set.face.transform = CATransform3DMakeScale(grown, grown, 1)
            set.face.opacity = Float(shown)
            let button = CGRect(x: place.lowerBound - origin.x, y: rest.minY - origin.y, width: place.upperBound - place.lowerBound, height: rest.height)
            let isOpen = isPressed || BarLock.shared.openItem == ObjectIdentifier(anchor)
            shade(set.glow, m, behind: button, isOpen ? .open : item.isActive ? .front : .rest, isDark: isDark)
            mark(&set, item, at: CGPoint(x: middle, y: rest.minY - origin.y + m.dotBottom + Metrics.dot / 2), isDark: isDark)
        }
        for id in gone {
            guard let set = layers.removeValue(forKey: id) else { continue }
            if set.x == nil || !hasDrawn { set.all.forEach { $0.removeFromSuperlayer() } } else { dying.append(set) }
        }
        fade(step)
        hasDrawn = true
    }

    /// The same shape as `ItemShade` in the bar.
    private func shade(_ layer: CALayer, _ metrics: Metrics, behind button: CGRect, _ state: ItemState, isDark: Bool) {
        let workspace = NSWorkspace.shared, look = metrics.appShade
        let paint = ItemPaint(state, isDark: isDark, onSolid: metrics.isSolid || workspace.accessibilityDisplayShouldReduceTransparency,
                              moreContrast: workspace.accessibilityDisplayShouldIncreaseContrast)
        layer.frame = button.insetBy(dx: look.inset, dy: (button.height - look.height) / 2)
        layer.cornerRadius = look.corner
        layer.backgroundColor = paint.fill.cgColor
        layer.borderColor = paint.line.cgColor
        layer.borderWidth = 1
    }

    /// The mark of an open app.
    private func mark(_ set: inout Layers, _ item: LensItem, at place: CGPoint, isDark: Bool) {
        set.dot.position = place
        set.dot.isHidden = !item.showsDot || set.shown < 0.8
        set.dot.backgroundColor = NSColor(white: isDark ? 1 : 0, alpha: 0.5).cgColor
    }

    /// Icons that are no longer in the bar go quickly, so they never lie under the ones that close the gap.
    private func fade(_ step: Double) {
        for i in dying.indices {
            dying[i].shown *= CGFloat(exp(-step / 0.02))
            let set = dying[i], size = 0.7 + 0.3 * set.shown
            set.face.transform = CATransform3DMakeScale(size, size, 1)
            set.face.opacity = Float(set.shown)
            set.glow.isHidden = true
            set.dot.isHidden = true
        }
        dying.filter { $0.shown < 0.03 }.forEach { $0.all.forEach { $0.removeFromSuperlayer() } }
        dying.removeAll { $0.shown < 0.03 }
        if !dying.isEmpty { isMoving = true }
    }

    private func first(_ row: LensRow) -> Anchor? { row.items.first.flatMap(anchor) }

    private func newLayers() -> Layers {
        let new = Layers()
        new.glow.cornerCurve = .continuous
        new.glow.zPosition = -1
        new.face.contentsGravity = .resizeAspect
        new.face.minificationFilter = .trilinear
        new.dot.bounds = CGRect(x: 0, y: 0, width: Metrics.dot, height: Metrics.dot)
        new.dot.cornerRadius = Metrics.dot / 2
        new.all.forEach { canvas.layer?.addSublayer($0) }
        return new
    }

    /// Draws the same view the bar shows, large enough for the largest size. There are 4 points around it for badges.
    private func render(_ item: LensItem, into layer: CALayer, size: CGSize, sharpness: CGFloat, isDark: Bool) {
        let box = CGSize(width: size.width + 8, height: size.height + 8)
        let renderer = ImageRenderer(content: item.face.frame(width: box.width, height: box.height).environment(\.colorScheme, isDark ? .dark : .light)
            .environment(\.displayScale, sharpness))
        renderer.scale = sharpness
        layer.bounds = CGRect(origin: .zero, size: box)
        layer.contentsScale = sharpness
        layer.contents = renderer.cgImage
    }

    // MARK: The name

    private let labelOwner = "dock-row"

    private func label(_ row: LensRow, at spot: Double, amount: Double) {
        guard row.showsLabels else { HoverLabel.shared.hide(labelOwner); return }
        // Check the previous slot first, but always read its current frame as the row can move.
        func hit(_ index: Int) -> (Anchor, NSRect)? {
            guard let anchor = anchor(row.items[index]) else { return nil }
            let frame = anchor.frame
            return spot >= frame.minX && spot < frame.maxX ? (anchor, frame) : nil
        }
        let previous = labelIndex
        if let previous, row.items.indices.contains(previous), let (anchor, frame) = hit(previous) {
            showLabel(row.items[previous], row, anchor, frame, amount)
            return
        }
        for index in row.items.indices where index != previous {
            guard let (anchor, frame) = hit(index) else { continue }
            labelIndex = index
            showLabel(row.items[index], row, anchor, frame, amount)
            return
        }
        labelIndex = nil
        HoverLabel.shared.hide(labelOwner)
    }

    private func showLabel(_ item: LensItem, _ row: LensRow, _ anchor: Anchor, _ rest: NSRect, _ amount: Double) {
        guard let label = item.label else { HoverLabel.shared.hide(labelOwner); return }
        guard row.isMagnified else {
            HoverLabel.shared.show(label, for: labelOwner, at: NSPoint(x: rest.midX, y: anchor.barTop + HoverLabel.gap))
            return
        }
        let range = Double(rest.minX)...Double(rest.maxX), icon = row.metrics.appIcon
        let place = row.lens.place(of: range, pointer: pointer, amount: amount), size = CGFloat(row.lens.scale(of: range, pointer: pointer, amount: amount))
        let top = max(anchor.barTop, rest.midY - icon / 2 + icon * size)
        let middle = amount > 0 ? CGFloat(place.lowerBound + place.upperBound) / 2 : rest.midX
        HoverLabel.shared.show(label, for: labelOwner, at: NSPoint(x: middle, y: top + HoverLabel.gap))
    }
}
