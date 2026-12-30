/// The helper reports both the choice it read and the shortcut it actually owns.
public struct EmergencyShortcut: Equatable, Sendable {
    public let requested: KeyCombo
    public let active: KeyCombo?

    /// A failed attempt leaves the previous registration intact.
    public init(requested: KeyCombo, standard: KeyCombo, previous: KeyCombo?, register: (KeyCombo) -> Bool) {
        self.requested = requested
        if requested == previous || register(requested) { active = requested }
        else if requested != standard && (standard == previous || register(standard)) { active = standard }
        else { active = previous }
    }

    public var message: [String: String] {
        var info = ["requestedCode": "\(requested.keyCode)", "requestedModifiers": "\(requested.modifiers)"]
        if let active {
            info["keyCode"] = "\(active.keyCode)"
            info["modifiers"] = "\(active.modifiers)"
        } else {
            info["unavailable"] = "1"
        }
        return info
    }

    public init?(message: [String: String], expecting choice: KeyCombo) {
        func combo(_ key: String, _ flags: String) -> KeyCombo? {
            guard let code = message[key].flatMap(Int.init), let modifiers = message[flags].flatMap(Int.init) else { return nil }
            let value = KeyCombo(keyCode: code, modifiers: modifiers)
            return value.isRepresentable ? value : nil
        }
        guard combo("requestedCode", "requestedModifiers") == choice else { return nil }
        requested = choice
        if message["unavailable"] == "1" { active = nil }
        else if let value = combo("keyCode", "modifiers") { active = value }
        else { return nil }
    }
}
