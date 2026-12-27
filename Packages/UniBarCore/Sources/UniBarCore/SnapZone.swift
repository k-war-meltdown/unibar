import CoreGraphics

/// The places a window can snap to.
public enum SnapZone: String, CaseIterable, Codable, Sendable {
    case left, right, fill, center, topLeft, topRight, bottomLeft, bottomRight, leftThird, middleThird, rightThird

    public func frame(in area: CGRect, gap: CGFloat, current: CGSize) -> CGRect {
        func cell(_ column: Int, of columns: Int, _ row: Int, of rows: Int) -> CGRect {
            let w = (area.width - gap * CGFloat(columns + 1)) / CGFloat(columns)
            let h = (area.height - gap * CGFloat(rows + 1)) / CGFloat(rows)
            return CGRect(x: area.minX + gap + CGFloat(column) * (w + gap), y: area.minY + gap + CGFloat(row) * (h + gap), width: w, height: h)
        }
        switch self {
        case .left: return cell(0, of: 2, 0, of: 1)
        case .right: return cell(1, of: 2, 0, of: 1)
        case .fill: return cell(0, of: 1, 0, of: 1)
        case .center:
            let w = min(current.width, area.width - 2 * gap), h = min(current.height, area.height - 2 * gap)
            return CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
        case .topLeft: return cell(0, of: 2, 0, of: 2)
        case .topRight: return cell(1, of: 2, 0, of: 2)
        case .bottomLeft: return cell(0, of: 2, 1, of: 2)
        case .bottomRight: return cell(1, of: 2, 1, of: 2)
        case .leftThird: return cell(0, of: 3, 0, of: 1)
        case .middleThird: return cell(1, of: 3, 0, of: 1)
        case .rightThird: return cell(2, of: 3, 0, of: 1)
        }
    }
}
