/// What a picture of a menu bar icon can be used for.
public enum GlyphRule {
    public enum Kind: Equatable, Sendable {
        /// White or black, as macOS wants menu bar icons. Its shape can be drawn in any color.
        case stencil
        case colored
        /// Empty, or with the bar behind it.
        case unusable
    }

    /// `pixels` has red, green, blue and alpha of each one, with the colors already multiplied by alpha as macOS gives them.
    public static func kind(_ pixels: [UInt8]) -> Kind {
        let total = pixels.count / 4
        var seen = 0, colorful = 0
        for i in 0..<total where pixels[i * 4 + 3] > 60 {
            seen += 1
            let parts = (Int(pixels[i * 4]), Int(pixels[i * 4 + 1]), Int(pixels[i * 4 + 2]))
            let high = max(parts.0, parts.1, parts.2), low = min(parts.0, parts.1, parts.2)
            if high > 40, high - low > high / 4 { colorful += 1 }
        }
        guard total > 0, seen * 200 > total, seen * 100 < total * 92 else { return .unusable }
        return colorful * 20 > seen ? .colored : .stencil
    }
}
