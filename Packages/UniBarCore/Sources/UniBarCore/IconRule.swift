/// One rule for every icon: only sizes macOS has a sharp version of, and always the version made for those pixels.
public enum IconRule {
    /// The sizes macOS 27 gives for an app's icon, in points. Each has a version for normal and one for Retina displays.
    public static let macOS = [16.0, 18, 24, 32, 128, 256, 512, 1024]

    /// Apps, folders and the Trash in the bar.
    public static func app(_ size: BarSize) -> Double {
        switch size { case .small: 18; case .medium: 24; case .large: 32 }
    }
    /// Menu bar icons.
    public static func small(_ size: BarSize) -> Double {
        switch size { case .small: 16; case .medium: 18; case .large: 24 }
    }

    /// The version to draw from.
    public struct Source: Equatable, Sendable {
        public var points: Double
        public var scale: Double
        public init(points: Double, scale: Double) { self.points = points; self.scale = scale }
        public var pixels: Double { points * scale }
    }
    /// The exact one, or the next larger one to be made smaller.
    public static func source(pixels: Int) -> Source {
        let all = macOS.map { Source(points: $0, scale: 1) } + macOS.map { Source(points: $0, scale: 2) }
        return all.filter { $0.pixels >= Double(pixels) }.min { ($0.pixels, $0.scale) < ($1.pixels, $1.scale) } ?? Source(points: 1024, scale: 2)
    }

    /// Some apps carry small versions that are not their icon: colored noise, or a logo from years ago. Both pictures have the same size,
    /// four bytes for each pixel. Measured with 115 apps: up to 40 is only the usual simpler drawing, and wrong pictures start at 43.
    public static func isOther(small: [UInt8], large: [UInt8]) -> Bool {
        let side = Int(Double(small.count / 4).squareRoot())
        guard side >= 8, small.count == large.count, small.count == side * side * 4 else { return false }
        // The colors in a grid of four by four fields.
        var fields = [Double](repeating: 0, count: 64), counts = fields
        for y in 0..<side { for x in 0..<side { for part in 0..<4 {
            let i = (y * side + x) * 4 + part, field = (y * 4 / side * 4 + x * 4 / side) * 4 + part
            fields[field] += Double(small[i]) - Double(large[i])
            counts[field] += 1
        } } }
        return zip(fields, counts).map { abs($0 / $1) }.reduce(0, +) / 64 > 42
    }
}
