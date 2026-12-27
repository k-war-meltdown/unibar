import SwiftUI
import UniBarCore

/// Where each zone sits in the popover. The pointer still belongs to the dragged window, so UniBar works out the zone itself.
enum SnapLayout {
    /// The space `PopoverCenter` puts around its content.
    static let padding = Metrics.popoverPadding
    static let groups: [[SnapZone]] = [[.left, .right], [.leftThird, .middleThird, .rightThird],
                                       [.topLeft, .topRight, .bottomLeft, .bottomRight], [.fill], [.center]]
    static let tile = CGSize(width: 104, height: 64)
    static let spacing: CGFloat = 10
    static let titleHeight: CGFloat = 26
    static var size: CGSize {
        CGSize(width: CGFloat(groups.count) * (tile.width + spacing) - spacing, height: titleHeight + tile.height)
    }

    /// One small display for each group. The origin is top left.
    static func tileFrame(_ index: Int) -> CGRect {
        CGRect(x: CGFloat(index) * (tile.width + spacing), y: titleHeight, width: tile.width, height: tile.height)
    }

    static func frame(_ zone: SnapZone, inTile index: Int) -> CGRect {
        zone.frame(in: tileFrame(index), gap: 4, current: CGSize(width: 52, height: 34))
    }

    static func zone(at point: CGPoint) -> SnapZone? {
        for (index, group) in groups.enumerated() {
            if let zone = group.first(where: { frame($0, inTile: index).insetBy(dx: -2, dy: -2).contains(point) }) { return zone }
        }
        return nil
    }
}

/// The layouts that open when a window is dragged onto the bar.
struct SnapView: View {
    let snapper: Snapper

    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(snapper.highlighted?.title ?? "Drop the window on a layout").font(.headline).frame(height: 18)
            ForEach(Array(SnapLayout.groups.enumerated()), id: \.offset) { index, group in
                let tile = SnapLayout.tileFrame(index)
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.08))
                    .frame(width: tile.width, height: tile.height).offset(x: tile.minX, y: tile.minY)
                ForEach(group, id: \.self) { zone in cell(zone, SnapLayout.frame(zone, inTile: index)) }
            }
        }
        .frame(width: SnapLayout.size.width, height: SnapLayout.size.height, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Window layouts")
        .accessibilityValue(snapper.highlighted?.title ?? "")
    }

    private func cell(_ zone: SnapZone, _ frame: CGRect) -> some View {
        let isOn = snapper.highlighted == zone
        return RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(isOn ? Color.accentColor : Color.primary.opacity(0.22))
            .overlay { if isOn { RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.primary, lineWidth: 1.5) } }
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
    }
}
