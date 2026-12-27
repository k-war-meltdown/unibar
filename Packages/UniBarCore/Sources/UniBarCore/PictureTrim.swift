import CoreGraphics

/// Finds the part of a picture that shows something.
public enum PictureTrim {
    /// `alpha` has one byte for each pixel, row by row from the top. Nil means that the picture is empty.
    public static func content(alpha: [UInt8], width: Int, height: Int) -> CGRect? {
        guard width > 0, height > 0, alpha.count >= width * height else { return nil }
        var left = width, right = -1, top = height, bottom = -1
        for y in 0..<height {
            let row = y * width
            guard let first = (0..<width).first(where: { alpha[row + $0] > 8 }),
                  let last = (0..<width).last(where: { alpha[row + $0] > 8 }) else { continue }
            left = min(left, first)
            right = max(right, last)
            top = min(top, y)
            bottom = y
        }
        return right < left ? nil : CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }
}

extension PictureTrim {
    /// Stage Manager tilts the windows at the side, so a picture of them is narrower than the window really is.
    public static func fits(picture: CGSize, window: CGSize) -> Bool {
        guard picture.height > 0, window.width > 0, window.height > 0 else { return false }
        return abs(picture.width / picture.height / (window.width / window.height) - 1) < 0.12
    }
}

/// Text whose place in the bar must not change while its numbers do.
public enum StableText {
    /// The text to measure: every digit counts as a zero.
    public static func measured(_ text: String) -> String { String(text.map { $0.isASCII && $0.isNumber ? "0" : $0 }) }
}

/// Which lines of a menu macOS draws.
public enum MenuLines {
    /// `isLine` tells for each entry whether it is a separator. Separators at the ends and next to each other are left out.
    public static func kept(_ isLine: [Bool]) -> [Int] {
        var kept: [Int] = []
        for i in isLine.indices where !isLine[i] || kept.last.map({ !isLine[$0] }) == true { kept.append(i) }
        while let last = kept.last, isLine[last] { kept.removeLast() }
        return kept
    }
}
