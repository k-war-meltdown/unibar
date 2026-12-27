import AppKit
import OSLog
import UniBarCore

/// The icons as macOS draws them, cut out of its hidden top bar. Most have one color there, so UniBar can draw their shape in its own.
@MainActor enum IconCamera {
    struct Picture: Equatable, Sendable {
        let image: CGImage
        let size: CGSize
        let kind: GlyphRule.Kind
        let pixels: [UInt8]
        static func == (a: Picture, b: Picture) -> Bool { a.kind == b.kind && a.size == b.size && a.pixels == b.pixels }
        /// macOS colors a template picture like the text around it.
        var shown: NSImage {
            let shown = NSImage(cgImage: image, size: size)
            shown.isTemplate = kind == .stencil
            return shown
        }
    }

    private static let log = Logger(subsystem: "UniBar", category: "icons")

    /// Nil when there was no good moment for it. Icons slide when others come and go, so a picture counts only when every icon was
    /// in the same place before and after it.
    static func take(_ icons: [TrayIcon]) async -> [String: Picture]? {
        guard CoverCamera.isAllowed, let place = icons.first?.frame, let strip = IconClick.strip(at: place) else { return nil }
        let before = await AXClient.shared.places(agent: strip.agent, strip: strip.id)
        guard !before.isEmpty, let picture = await WindowCamera.picture(of: strip.id, sharp: true, urgent: false),
              await AXClient.shared.places(agent: strip.agent, strip: strip.id) == before else { return nil }
        let ids = Set(icons.map(\.id))
        let found = await cut(picture, of: strip.frame, at: before.filter { ids.contains($0.key) })
        func count(_ kind: GlyphRule.Kind) -> Int { found.values.count { $0.kind == kind } }
        log.notice("\(count(.stencil)) in one color, \(count(.colored)) in color, \(count(.unusable)) not usable, \(ids.count) asked for")
        return found
    }

    @concurrent nonisolated static func cut(_ picture: CGImage, of strip: CGRect, at places: [String: CGRect]) async -> [String: Picture] {
        let scale = CGFloat(picture.width) / strip.width
        var found: [String: Picture] = [:]
        for (id, place) in places {
            let part = CGRect(x: (place.minX - strip.minX) * scale, y: 0, width: place.width * scale, height: CGFloat(picture.height)).integral
            guard let piece = picture.cropping(to: part), let whole = pixels(piece) else { continue }
            let kind = GlyphRule.kind(whole)
            // Without the empty space around it, every icon gets the same space. Above and below stay equal, so it keeps its height in the bar.
            let alpha = stride(from: 3, to: whole.count, by: 4).map { whole[$0] }
            guard kind != .unusable, let content = PictureTrim.content(alpha: alpha, width: piece.width, height: piece.height) else {
                found[id] = Picture(image: piece, size: place.size, kind: .unusable, pixels: [])
                continue
            }
            let edge = min(content.minY, CGFloat(piece.height) - content.maxY)
            let box = CGRect(x: content.minX, y: edge, width: content.width, height: CGFloat(piece.height) - 2 * edge)
            guard let glyph = piece.cropping(to: box), let own = pixels(glyph) else { continue }
            found[id] = Picture(image: glyph, size: CGSize(width: box.width / scale, height: box.height / scale), kind: kind, pixels: own)
        }
        return found
    }

    private nonisolated static func pixels(_ image: CGImage) -> [UInt8]? {
        guard image.width > 0, image.height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let isDrawn = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return isDrawn ? bytes : nil
    }
}

/// When it is time for new pictures: at once when an icon comes, goes or changes, and now and then for icons that change by themselves.
struct PictureClock {
    private var looks: [String] = []
    private var takenAt = Date.distantPast
    mutating func isDue(_ icons: [TrayIcon], now: Date = .now) -> Bool {
        let new = icons.map { "\($0.id) \(Int($0.frame.width)) \($0.isOn)" }
        guard new != looks || now.timeIntervalSince(takenAt) >= 30 else { return false }
        (looks, takenAt) = (new, now)
        return true
    }
    /// After a click the icon can look different.
    mutating func again() { takenAt = .distantPast }
}
