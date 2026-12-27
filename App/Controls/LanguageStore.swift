import AppKit
import Carbon.HIToolbox
import Observation

/// One keyboard layout or input method that the user turned on.
struct InputSource: Sendable, Identifiable, Equatable {
    var id: String
    var name: String
    var short: String
}

/// The keyboard language, and the others to choose from.
@MainActor @Observable final class LanguageStore {
    private(set) var sources: [InputSource] = []
    private(set) var current = ""
    @ObservationIgnored private var watches: [DistributedWatch] = []

    var shortName: String { sources.first { $0.id == current }?.short ?? "–" }
    var name: String { sources.first { $0.id == current }?.name ?? "Unknown" }

    func start() {
        stop()
        let names = [kTISNotifySelectedKeyboardInputSourceChanged as String, kTISNotifyEnabledKeyboardInputSourcesChanged as String]
        watches = names.map { name in DistributedWatch(name) { [weak self] _ in self?.read() } }
        read()
    }

    func stop() {
        watches.forEach { $0.stop() }
        watches = []
    }

    private func read() {
        let found = Self.list().compactMap { Self.describe($0) }
        if found != sources { sources = found }
        let id = TISCopyCurrentKeyboardInputSource().flatMap { Self.text($0.takeRetainedValue(), kTISPropertyInputSourceID as String) } ?? ""
        if id != current { current = id }
    }

    func select(_ source: InputSource) {
        guard let match = Self.list().first(where: { Self.text($0, kTISPropertyInputSourceID as String) == source.id }) else { return }
        if TISSelectInputSource(match) == noErr { current = source.id }
    }

    func selectNext() {
        guard sources.count > 1, let index = sources.firstIndex(where: { $0.id == current }) else { return }
        select(sources[(index + 1) % sources.count])
    }

    /// The emoji viewer. The app's own command puts the emoji where the user is typing, so it comes first.
    func showEmoji(_ menus: MenuController) {
        PopoverCenter.shared.close()
        Task {
            for title in menus.titles.dropFirst().prefix(5) {
                guard let menu = title.submenu else { continue }
                for line in await AXClient.shared.lines(ofMenu: menu) where line.title == "Emoji & Symbols" {
                    if await AXClient.shared.press(line.node) { return }
                }
            }
            NSApp.orderFrontCharacterPalette(nil)
        }
    }

    // MARK: Reading. These calls belong to the main thread.

    private static func list() -> [TISInputSource] {
        let wanted: [String: Any] = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
                                     kTISPropertyInputSourceIsSelectCapable as String: true]
        return TISCreateInputSourceList(wanted as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource] ?? []
    }

    private static func text(_ source: TISInputSource, _ key: String) -> String? {
        guard let value = TISGetInputSourceProperty(source, key as CFString) else { return nil }
        return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
    }

    private static func describe(_ source: TISInputSource) -> InputSource? {
        guard let id = text(source, kTISPropertyInputSourceID as String) else { return nil }
        let name = text(source, kTISPropertyLocalizedName as String) ?? id
        // "com.apple.keylayout.US" is shown as US. Longer names use the language: French becomes FR.
        let last = id.split(separator: ".").last.map(String.init) ?? id
        if last.count <= 3 { return InputSource(id: id, name: name, short: last.uppercased()) }
        var languages: [String] = []
        if let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages as String as CFString) {
            languages = Unmanaged<CFArray>.fromOpaque(value).takeUnretainedValue() as? [String] ?? []
        }
        let code = languages.first?.split(separator: "-").first.map(String.init) ?? String(name.prefix(2))
        return InputSource(id: id, name: name, short: code.uppercased())
    }
}
