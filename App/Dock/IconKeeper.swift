import AppKit
import UniBarCore
import UniformTypeIdentifiers

/// The real icons of apps on other disks, kept in UniBar's own folder. After the login the disk can come minutes later,
/// and until then macOS has only a stand-in.
@MainActor final class IconKeeper {
    private static let folder = JournalFile.standard.url.deletingLastPathComponent().appending(path: "icons")
    /// The icons macOS gives when it has nothing better: for any app, any file, any folder, and an app that is not there.
    private lazy var standIns = Set(([UTType.applicationBundle, .data, .item, .folder].map { NSWorkspace.shared.icon(for: $0) }
        + [NSWorkspace.shared.icon(forFile: "/Volumes/none/none.app")]).compactMap { Self.sample($0) })

    private func file(_ id: String) -> URL {
        Self.folder.appending(path: id.map { $0.isLetter || $0.isNumber || $0 == "." ? String($0) : "_" }.joined() + ".tiff")
    }

    func saved(_ id: String) -> NSImage? { NSImage(contentsOf: file(id)) }

    /// True when macOS did not find the icon of the app, and gave the one every app without an icon has.
    func isStandIn(_ image: NSImage) -> Bool { Self.sample(image).map(standIns.contains) ?? true }

    /// A copy of its own, with every size macOS has for the places in UniBar. macOS's icons are read from the disk when they are drawn,
    /// and then the disk can be gone.
    func freeze(_ image: NSImage, as id: String) -> NSImage {
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let maps = IconRule.macOS.filter { $0 <= 128 }.flatMap { points in
            [1.0, 2].compactMap { scale -> NSBitmapImageRep? in
                let source = IconRule.Source(points: points, scale: scale), map = SharpIcons.draw(image, Int(source.pixels), from: source, isDark: isDark)
                map?.size = NSSize(width: points, height: points)
                return map
            }
        }
        guard !maps.isEmpty else { return image }
        let still = NSImage(size: NSSize(width: 128, height: 128))
        still.addRepresentations(maps)
        let packed: [NSBitmapImageRep.PropertyKey: Any] = [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue]
        if let data = NSBitmapImageRep.representationOfImageReps(in: maps, using: .tiff, properties: packed) {
            let file = file(id)
            Task.detached(priority: .utility) {
                if (try? Data(contentsOf: file)) == data { return }
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
            }
        }
        return still
    }

    /// Icons of apps that are no longer kept in the bar are not needed.
    func keep(only ids: [String]) {
        let names = Set(ids.map { file($0).lastPathComponent }), folder = Self.folder
        Task.detached(priority: .utility) {
            for old in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !names.contains(old) {
                try? FileManager.default.removeItem(at: folder.appending(path: old))
            }
        }
    }

    private static func draw(_ image: NSImage, side: Int) -> NSBitmapImageRep? {
        guard let map = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: map) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        return map
    }
    private static func sample(_ image: NSImage) -> Data? {
        draw(image, side: 32).flatMap { map in map.bitmapData.map { Data(bytes: $0, count: map.bytesPerRow * map.pixelsHigh) } }
    }
}
