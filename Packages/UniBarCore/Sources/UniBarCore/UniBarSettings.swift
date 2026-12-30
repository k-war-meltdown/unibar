import Carbon.HIToolbox
import Foundation

public enum BarSize: String, Codable, CaseIterable, Sendable { case small, medium, large }
public enum BarLook: String, Codable, CaseIterable, Sendable { case automatic, light, dark }
public enum Grouping: String, Codable, CaseIterable, Sendable { case off, on, whenShort }
public enum TitleStyle: String, Codable, CaseIterable, Sendable { case window, app, none }
/// What an app's icon does under the pointer.
public enum HoverEffect: String, Codable, CaseIterable, Sendable { case none, highlight, lift, magnify }
/// What appears above the icon under the pointer.
public enum HoverShows: String, Codable, CaseIterable, Sendable { case previews, name, nothing }

/// A keyboard shortcut in the numbers macOS uses to register it.
public struct KeyCombo: Codable, Equatable, Sendable {
    public var keyCode: Int
    public var modifiers: Int
    public init(keyCode: Int, modifiers: Int) { self.keyCode = keyCode; self.modifiers = modifiers }

    /// The macOS virtual keyboard and the four Carbon modifier bits recorded by UniBar.
    private static let functionKeys: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    public var isRepresentable: Bool {
        let required = controlKey | optionKey | cmdKey
        return (0...127).contains(keyCode) && modifiers & ~(required | shiftKey) == 0
            && (modifiers & required != 0 || Self.functionKeys.contains(keyCode))
    }
}

/// Everything the user can change. Every field has a default, so older files keep working.
public struct UniBarSettings: Codable, Equatable, Sendable {
    /// Raised when a field gets another meaning. `SettingsFile.load` brings older files up to date once.
    public var version = 3
    public var mode = BarMode.native
    public var guardInFullScreen = true
    public var welcomeDone = false

    public var size = BarSize.medium
    public var look = BarLook.automatic
    public var edgeToEdge = true
    public var material = BarGlass.frosted
    /// These run from 0 to 1. Background: see-through to solid. Depth: flat to deep glass. Roundness: square to round.
    public var background = 0.0
    public var depth = 0.0
    public var roundness = 0.0
    public var tint = BarTint.none
    /// Only a floating bar has margins.
    public var sideMargin = 8.0
    public var bottomMargin = 6.0
    /// The bar goes away by itself and comes back at the bottom edge. All times are in seconds.
    public var autoHide = false
    public var autoHideShowDelay = 0.0
    public var autoHideHideDelay = 0.4
    public var autoHideDuration = 0.2

    public var sectionOrder = SectionID.allCases
    public var hiddenSections: [SectionID] = []
    /// The section that shrinks first comes first. Empty means UniBar's own order.
    public var compactOrder: [SectionID] = []

    public var pinned: [String] = []
    /// Where pinned apps on other disks are, so that they keep their place while the disk is away.
    public var externalApps: [String: String] = [:]
    public var dockImported = false
    public var launcherPinned: [String] = []
    public var launchCounts: [String: Int] = [:]
    /// The launcher opens with recent work. Off also stops remembering files.
    public var showContinue = true
    public var continuePinned: [String] = []
    public var continueHidden: [String] = []
    /// Titles of closed windows, for a few days. Never of the apps in `continueSkips`.
    public var remembersWindows = true
    public var continueSkips: [String] = []
    /// Menu commands that stand in the bar, by the app they belong to.
    public var keptCommands: [String: [KeptCommand]] = [:]
    /// New downloads and screenshots in the launcher. UniBar looks into the two folders only after the user has agreed there.
    public var showArrivals = true
    public var arrivalsAllowed = false
    public var closedApps = BarPlace.fold
    public var recentApps = BarPlace.fold
    public var autoExpandApps = true
    public var showFolders = true
    public var showTrash = true
    public var recents: [String] = []
    public var folders: [String] = []
    public var foldersSetUp = false

    public var hoverEffect = HoverEffect.magnify
    public var hoverShows = HoverShows.previews
    public var runningAppPopups = true
    public var runningAppHover: HoverShows { runningAppPopups ? hoverShows : .nothing }
    /// From 0 to 1.
    public var hoverStrength = 0.45
    public var hoverSmoothness = 0.4
    /// Seconds until the window previews open.
    public var hoverDelay = 0.35

    public var trayOrder: [String] = []
    public var trayHidden: [String] = []
    /// The icons as they are in the menu bar of macOS, mostly in one color. Without Screen Recording the apps' own icons show.
    public var trayPictures = true
    public var showLoad = false
    /// How many small icons stand in the bar. The rest is behind the arrow.
    public var trayCount = 4
    public static let allIcons = 99
    /// macOS's own pills between the small icons.
    public var showNowPlaying = true
    public var showAppControl = true
    public var showOtherPills = true
    /// One button for sound, Wi-Fi, Bluetooth and language, or one for each.
    public var singleControls = false

    /// On: one icon for each app. Off: one button for each window.
    public var windowButtons = Grouping.off
    public var titles = TitleStyle.app
    /// Pictures in the window switcher and in the window list that a click opens. `hoverShows` decides about the pointer.
    public var previews = true
    public var keepClear = true
    public var keepClearSkips: [String] = []
    public var snapping = true
    public var reverseScroll = false
    public var focusShortcuts: [String] = []
    public var shortcuts: [String: KeyCombo] = [:]

    public init() {}
}

extension UniBarSettings {
    /// Also true for a floating bar without any space around it.
    public var touchesEdges: Bool { edgeToEdge || sideMargin < 0.5 && bottomMargin < 0.5 && roundness < 0.02 }
    /// A bar that hides itself takes no space, so windows can use the whole screen.
    public var keepsWindowsClear: Bool { keepClear && !autoHide }
    /// Names stand beside the icons, as far as there is room. This is the user's choice, not what fits right now.
    public var showsNames: Bool { titles != .none && windowButtons != .on }

    public func shows(pillOf owner: String) -> Bool {
        switch owner {
        case LivePill.media: showNowPlaying
        case LivePill.appControl: showAppControl
        default: showOtherPills
        }
    }
    /// Only UniBar hides it. The real pill stays in the top bar.
    public mutating func hide(pillOf owner: String) {
        switch owner {
        case LivePill.media: showNowPlaying = false
        case LivePill.appControl: showAppControl = false
        default: showOtherPills = false
        }
    }
}

public struct SettingsFile: Sendable {
    public let url: URL
    public init(url: URL) { self.url = url }
    public static var standard: SettingsFile {
        SettingsFile(url: URL.applicationSupportDirectory.appending(path: "UniBar/settings.json"))
    }

    public func load() -> UniBarSettings { (try? loadForEditing()) ?? UniBarSettings() }

    /// Only a missing file or a successful backup permits a fresh start. Read errors must disable saving.
    public func loadForEditing() throws -> UniBarSettings {
        try read(keepBrokenFile: true)
    }

    /// The helper only needs to read the settings. It must not move files out from under the app.
    public func read(keepBrokenFile: Bool = false) throws -> UniBarSettings {
        let data: Data
        do { data = try Data(contentsOf: url) } catch CocoaError.fileReadNoSuchFile {
            var info = stat()
            guard lstat(url.path, &info) != 0, errno == ENOENT else { throw CocoaError(.fileReadNoSuchFile) }
            return UniBarSettings()
        }
        do {
            guard var saved = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let base = try JSONSerialization.jsonObject(with: JSONEncoder().encode(UniBarSettings())) as? [String: Any]
            else { throw CocoaError(.fileReadCorruptFile) }
            // One bad shortcut should not discard all the user's other choices.
            if let shortcuts = saved["shortcuts"] as? [String: Any] {
                saved["shortcuts"] = shortcuts.filter { _, value in
                    guard let fields = value as? [String: Any], let bytes = try? JSONSerialization.data(withJSONObject: fields),
                          let combo = try? JSONDecoder().decode(KeyCombo.self, from: bytes) else { return false }
                    return combo.isRepresentable
                }
            }
            let merged = try JSONSerialization.data(withJSONObject: base.merging(saved) { $1 })
            var settings = try JSONDecoder().decode(UniBarSettings.self, from: merged)
            let version = saved["version"] as? Int ?? 1
            // Until version 2, two switches had to be on for previews under the pointer.
            if version < 2, !settings.previews, settings.hoverShows == .previews { settings.hoverShows = .name }
            // Version 3 is the quiet style. It takes the place of the two old ready styles. One that somebody made for themselves stays.
            if version < 3 {
                let look = (settings.material, settings.background, settings.depth)
                if look == (.frosted, 0, 0.35) || look == (.clear, 0, 0.5) { ReadyStyle.native.apply(to: &settings) }
                settings.trayPictures = true
            }
            settings.version = UniBarSettings().version
            return settings
        } catch {
            guard keepBrokenFile else { throw error }
            let folder = url.deletingLastPathComponent()
            let broken = folder.appending(path: "settings.broken.json")
            if renamex_np(url.path, broken.path, UInt32(RENAME_EXCL)) != 0 {
                guard errno == EEXIST else { throw error }
                let another = folder.appending(path: "settings.broken-\(UUID()).json")
                try FileManager.default.moveItem(at: url, to: another)
            }
            return UniBarSettings()
        }
    }

    public func save(_ settings: UniBarSettings) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: url, options: .atomic)
    }
}
