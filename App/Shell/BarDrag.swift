import AppKit
import SwiftUI
import UniBarCore

/// One step of a drag along the bar.
struct ItemDrag {
    enum Phase { case began, moved, ended, cancelled }
    var phase: Phase
    /// Points to the right of where it started.
    var distance: CGFloat
    /// Letting go now removes the item.
    var removes = false
}

/// What is being dragged along the bar, and how far its neighbors have moved aside.
@MainActor @Observable final class BarDrag {
    static let shared = BarDrag()
    private(set) var id: String?
    private(set) var distance: CGFloat = 0
    private(set) var removes = false
    private var shifts: [String: CGFloat] = [:]
    @ObservationIgnored private var middles: [String: Double] = [:]
    @ObservationIgnored private var start = 0.0
    @ObservationIgnored private var width = 0.0

    /// `row` holds the items that can change places with this one, by their names in the registry.
    func follow(_ id: String, _ step: ItemDrag, in row: [String]) {
        switch step.phase {
        case .began: begin(id, row); move(id, step)
        case .moved: move(id, step)
        case .ended, .cancelled: end()
        }
    }

    private func begin(_ id: String, _ row: [String]) {
        let places = ItemRegistry.shared.entries
        guard let own = places[id]?.anchor.frame, own.width > 0 else { return }
        (start, width) = (Double(own.midX), Double(own.width))
        middles = Dictionary(row.compactMap { name in places[name].map { (name, Double($0.anchor.frame.midX)) } }) { first, _ in first }
        middles[id] = start
        self.id = id
    }

    private func move(_ id: String, _ step: ItemDrag) {
        guard self.id == id else { return }
        distance = step.distance
        if removes != step.removes { withAnimation(.hover) { removes = step.removes } }
        var new: [String: CGFloat] = [:]
        if !removes {
            for (name, middle) in middles where name != id {
                let shift = DragRoom.shift(of: middle, from: start, pointer: start + Double(distance), width: width)
                if shift != 0 { new[name] = CGFloat(shift) }
            }
        }
        if new != shifts { withAnimation(.bar) { shifts = new } }
        guard removes else { HoverLabel.shared.hide(id); return }
        let pointer = NSEvent.mouseLocation
        HoverLabel.shared.show("Remove", for: id, at: NSPoint(x: pointer.x, y: pointer.y + 14), isDragging: true)
    }

    /// The order of `ids` with the dragged item in its new place. Ask before the drag has ended.
    func order(_ ids: [String], name: (String) -> String) -> [String] {
        guard let id, let dragged = ids.first(where: { name($0) == id }) else { return ids }
        let own = Dictionary(ids.compactMap { item in middles[name(item)].map { (item, $0) } }) { first, _ in first }
        return DragRoom.order(ids, moving: dragged, pointer: start + Double(distance), middles: own)
    }

    /// Everything glides to its place: the dragged item from under the pointer, and the others from where they made room.
    private func end() {
        if let id { HoverLabel.shared.hide(id) }
        middles = [:]
        withAnimation(.bar) { (id, distance, shifts, removes) = (nil, 0, [:], false) }
    }

    func offset(of name: String) -> CGFloat {
        guard let id else { return 0 }
        return name == id ? distance : shifts[name] ?? 0
    }
}
