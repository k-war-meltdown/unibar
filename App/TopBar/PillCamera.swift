import AppKit
import Observation
import SwiftUI
import UniBarCore

/// Shows macOS's own pills in UniBar: not drawn again, but single pictures of the real ones in the hidden top bar.
/// It never records. During a recording macOS adds a pill of its own, and when the bar is full it takes the app-control mark out.
@MainActor @Observable final class PillCamera {
    static let shared = PillCamera()
    /// Only pills with a picture stand in the bar: UniBar never draws one itself.
    private(set) var pictures: [String: NSImage] = [:]

    @ObservationIgnored private var pills: [TrayIcon] = []
    @ObservationIgnored private var looks: [String] = []
    /// While something plays, the picture follows its cover.
    @ObservationIgnored private var follows = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var spaceWatch: NSObjectProtocol?

    private init() {
        // Every desktop has its own top bar.
        spaceWatch = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.take() }
        }
    }

    /// A new picture is taken when a pill comes or changes. While something plays, one every few seconds follows its cover.
    func show(_ new: [TrayIcon], isPlaying: Bool) {
        pills = new
        if let agent = new.first?.pid { PillPanel.shared.listen(agent) }
        let now = new.map { "\($0.id) \($0.text) \(Int($0.frame.width)) \($0.pillOwner == LivePill.media && isPlaying)" }
        let ids = Set(new.map(\.id))
        if pictures.keys.contains(where: { !ids.contains($0) }) { pictures = pictures.filter { ids.contains($0.key) } }
        guard now != looks else { return }
        looks = now
        follows = isPlaying && new.contains { $0.pillOwner == LivePill.media }
        take()
    }

    func stop() {
        work?.cancel()
        follows = false
        pills = []
        looks = []
        pictures = [:]
    }

    private func take() {
        work?.cancel()
        guard !pills.isEmpty, CoverCamera.isAllowed else { return }
        work = Task { [weak self] in
            for delay in [150, 1200] {                 // a pill that has just come is still growing
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled else { return }
                await self?.shoot()
            }
            // After unlocking, the top bar can need a while to come back.
            for _ in 0..<5 where self?.isMissing == true {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { await self?.shoot() }
            }
            while self?.follows == true, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { await self?.shoot() }
            }
        }
    }

    private var isMissing: Bool { pills.contains { pictures[$0.id] == nil } }

    /// Pills slide when others come and go. A picture counts only when every pill was in the same place before and after it.
    private func shoot() async {
        let pills = pills, before = await Self.places(pills)
        guard let first = before.values.first, let strip = IconClick.strip(at: first) else { return }
        let picture = await WindowCamera.picture(of: strip.id, sharp: true, urgent: false)
        guard let picture, await Self.places(pills) == before, !Task.isCancelled else { return }
        let scale = CGFloat(picture.width) / strip.frame.width
        var new = pictures
        for (id, place) in before {
            let part = CGRect(x: place.minX - 1 - strip.frame.minX, y: place.minY - 1 - strip.frame.minY, width: place.width + 2, height: place.height + 2)
            let pixels = CGRect(x: part.minX * scale, y: part.minY * scale, width: part.width * scale, height: part.height * scale).integral
            guard let cut = picture.cropping(to: pixels), WindowPreview.showsSomething(cut) else { continue }
            new[id] = NSImage(cgImage: cut, size: part.size)
        }
        withAnimation(.hover) { pictures = new }
    }

    private static func places(_ pills: [TrayIcon]) async -> [String: CGRect] {
        var places: [String: CGRect] = [:]
        for pill in pills {
            guard let node = await TrayOpener.pill(pill), let frame = await AXClient.shared.frame(node), frame.width > 1 else { continue }
            places[pill.id] = frame
        }
        return places
    }
}

/// One of macOS's pills between the small icons.
struct PillPicture: View {
    let icon: TrayIcon
    @MainActor static func width(_ icon: TrayIcon) -> CGFloat { (PillCamera.shared.pictures[icon.id]?.size.width ?? 0) + 6 }
    var body: some View { if let picture = PillCamera.shared.pictures[icon.id] { Image(nsImage: picture) } }
}
