import Foundation

/// What UniBar has found out by itself about the windows of tray icons. It is kept apart from the settings, because a change there
/// draws the whole bar again.
@MainActor final class Learned {
    static let shared = Learned()
    /// Where each icon's window opened last time (x, y, width, height).
    var openPlaces: [String: [Double]] { didSet { save(openPlaces, oldValue, "openPlaces") } }
    /// Icons whose window cannot be moved, with its place.
    var fixedWindows: [String: [Double]] { didSet { save(fixedWindows, oldValue, "fixedWindows") } }
    /// Icons whose window jumps back to the top while it fills. Their cover stays longer.
    var jumping: [String: [Double]] { didSet { save(jumping, oldValue, "jumpingWindows") } }

    private init() {
        func read(_ name: String) -> [String: [Double]] { UserDefaults.standard.dictionary(forKey: name) as? [String: [Double]] ?? [:] }
        (openPlaces, fixedWindows, jumping) = (read("openPlaces"), read("fixedWindows"), read("jumpingWindows"))
    }
    private func save(_ new: [String: [Double]], _ old: [String: [Double]], _ name: String) { if new != old { UserDefaults.standard.set(new, forKey: name) } }
}
