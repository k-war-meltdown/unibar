import AppKit
import SwiftUI
import UniBarCore

/// The only way UniBar draws an icon, of whatever app, file or disk: made for exactly the pixels it covers, so nothing is ever stretched
/// or squeezed on the screen.
struct IconView: View {
    let image: NSImage
    let size: CGFloat
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var scheme

    init(_ image: NSImage, size: CGFloat) { (self.image, self.size) = (image, size) }

    var body: some View {
        Image(nsImage: SharpIcons.shared.icon(image, points: size, scale: scale, isDark: scheme == .dark)).resizable().interpolation(.high)
            .frame(width: size, height: size)
    }
}

/// Makes icons for exact sizes and keeps them as long as their original is in use.
@MainActor final class SharpIcons {
    static let shared = SharpIcons()
    private final class Made { var sizes: [Int: NSImage] = [:]; var usesLarge: [Bool: Bool] = [:] }
    private let made = NSMapTable<NSImage, Made>.weakToStrongObjects()

    func icon(_ image: NSImage, points: CGFloat, scale: CGFloat, isDark: Bool) -> NSImage {
        let pixels = max(1, Int((points * scale).rounded())), key = pixels * 2 + (isDark ? 1 : 0)
        let known = made.object(forKey: image) ?? Made()
        if let done = known.sizes[key] { return done }
        // An app is judged once, so its icon looks the same at every size.
        let usesLarge = known.usesLarge[isDark] ?? Self.hasOtherSmallVersions(image, isDark: isDark)
        known.usesLarge[isDark] = usesLarge
        let source = IconRule.source(pixels: pixels)
        guard let map = Self.draw(image, pixels, from: usesLarge && source.pixels < Self.large.pixels ? Self.large : source, isDark: isDark) else { return image }
        map.size = NSSize(width: points, height: points)
        let sharp = NSImage(size: map.size)
        sharp.addRepresentation(map)
        // The hover of the Dock asks for in-between sizes, so there can be a few, but never many.
        if known.sizes.count > 12 { known.sizes = [:] }
        known.sizes[key] = sharp
        made.setObject(known, forKey: image)
        return sharp
    }

    private static let large = IconRule.Source(points: 128, scale: 2)
    private static func hasOtherSmallVersions(_ image: NSImage, isDark: Bool) -> Bool {
        guard let small = draw(image, 16, from: IconRule.source(pixels: 16), isDark: isDark),
              let large = draw(image, 16, from: large, isDark: isDark) else { return false }
        return IconRule.isOther(small: bytes(small), large: bytes(large))
    }

    /// macOS chooses the version by the size in points and the scale. An odd size is made from a larger one in one careful step.
    static func draw(_ image: NSImage, _ pixels: Int, from source: IconRule.Source, isDark: Bool) -> NSBitmapImageRep? {
        guard let first = canvas(Int(source.pixels)), let context = NSGraphicsContext(bitmapImageRep: first) else { return nil }
        context.cgContext.scaleBy(x: source.scale, y: source.scale)
        paint(context, isDark) { image.draw(in: NSRect(x: 0, y: 0, width: source.points, height: source.points)) }
        if first.pixelsWide == pixels { return first }
        guard let picture = first.cgImage, let small = canvas(pixels), let second = NSGraphicsContext(bitmapImageRep: small) else { return first }
        second.cgContext.interpolationQuality = .high
        second.cgContext.draw(picture, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        return small
    }

    private static func paint(_ context: NSGraphicsContext, _ isDark: Bool, _ action: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        NSAppearance(named: isDark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance(action)
    }
    private static func canvas(_ pixels: Int) -> NSBitmapImageRep? {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                         colorSpaceName: .deviceRGB, bytesPerRow: pixels * 4, bitsPerPixel: 32)
    }
    private static func bytes(_ map: NSBitmapImageRep) -> [UInt8] {
        map.bitmapData.map { Array(UnsafeBufferPointer(start: $0, count: map.bytesPerRow * map.pixelsHigh)) } ?? []
    }
}
