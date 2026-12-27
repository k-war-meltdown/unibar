import CoreGraphics
import UniBarCore

/// A small picture of one window. macOS may show its purple dot for a moment. Needs the Screen Recording permission.
/// Stage Manager shrinks and tilts the windows at the side, and then no way gives their full picture. The answer is nil in that
/// case, and `PreviewCache` uses the picture from when the window was last in front.
enum WindowPreview {
    static func image(of source: WindowInfo, width: Int = 440, patience: Int = 2) async -> CGImage? {
        let id = source.id, shape = source.frame.size
        guard let whole = await WindowCamera.picture(of: id, urgent: false, patience: patience) else { return nil }
        return await Task.detached(priority: .userInitiated) { small(whole, width, shape) }.value
    }

    /// Cuts off empty borders and makes the picture small, so it needs little memory. Nil for an empty picture.
    static func small(_ image: CGImage, _ width: Int, _ window: CGSize) -> CGImage? {
        guard let part = content(of: image) else { return nil }
        let x = CGFloat(image.width) / 220, y = CGFloat(image.height) / 220
        let area = CGRect(x: part.minX * x, y: part.minY * y, width: part.width * x, height: part.height * y).integral
        guard part.width > 110, part.height > 110 else { return nil }           // shrunk by Stage Manager
        guard PictureTrim.fits(picture: area.size, window: window) else { return nil }
        guard let cut = part.width > 216 && part.height > 216 ? image : image.cropping(to: area), cut.width > 0 else { return nil }
        let scale = min(1, CGFloat(width) / CGFloat(cut.width), CGFloat(width) / CGFloat(cut.height))
        return draw(cut, CGSize(width: max(1, CGFloat(cut.width) * scale), height: max(1, CGFloat(cut.height) * scale)))?.makeImage()
    }

    static func showsSomething(_ image: CGImage) -> Bool { content(of: image) != nil }

    /// The part that is not empty, in a picture scaled to 220 by 220.
    static func content(of image: CGImage) -> CGRect? {
        guard let probe = draw(image, CGSize(width: 220, height: 220)), let bytes = probe.data else { return nil }
        let row = probe.bytesPerRow, pixels = bytes.assumingMemoryBound(to: UInt8.self)
        return PictureTrim.content(alpha: (0..<220).flatMap { y in (0..<220).map { pixels[y * row + $0 * 4 + 3] } }, width: 220, height: 220)
    }

    private static func draw(_ image: CGImage, _ size: CGSize) -> CGContext? {
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.interpolationQuality = .high
        context?.draw(image, in: CGRect(origin: .zero, size: CGSize(width: Int(size.width), height: Int(size.height))))
        return context
    }
}
