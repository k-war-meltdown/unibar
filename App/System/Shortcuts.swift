import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI
import UniBarCore

/// Every global shortcut of UniBar: registers them, notes the ones macOS refuses, and records new ones.
@MainActor @Observable final class ShortcutCenter {
    static let shared = ShortcutCenter()

    /// One shortcut and what it does. `hotKeyID` tells macOS's events apart.
    struct Definition: Identifiable {
        let id: String
        let title: String
        let hotKeyID: UInt32
        let standard: KeyCombo
        let action: @MainActor () -> Void
        var isSnapping: Bool { (10...14).contains(hotKeyID) }
    }

    /// The rescue helper owns this one. UniBar only records it.
    static let emergencyID = "emergency"
    static let emergencyStandard = KeyCombo(keyCode: kVK_ANSI_B, modifiers: controlKey | optionKey | cmdKey)

    private(set) var definitions: [Definition] = []
    /// The shortcuts macOS did not accept, or that are used twice.
    private(set) var refused: Set<String> = []
    /// The shortcut that waits for new keys now.
    private(set) var recording: String?
    private(set) var voiceOverRuns = false
    /// The emergency keys the rescue helper has really registered. It registers them, so only it knows whether macOS took them.
    private var response: EmergencyShortcut?
    private var responder: NSRunningApplication?
    @ObservationIgnored private var request: String?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var askedAt: ContinuousClock.Instant?
    private var choice: KeyCombo { settings?.value.shortcuts[Self.emergencyID] ?? Self.emergencyStandard }
    var emergencyInUse: KeyCombo? {
        guard response?.requested == choice, responder?.isTerminated == false else { return nil }
        return response?.active
    }
    var emergencyStatus: String {
        if let emergencyInUse { return KeyComboText.text(emergencyInUse) }
        return response?.requested == choice ? "Unavailable" : "Unconfirmed"
    }

    @ObservationIgnored private var settings: SettingsStore?
    @ObservationIgnored private var keys: [HotKey] = []
    @ObservationIgnored private var registered: [String: KeyCombo]?
    @ObservationIgnored private var voiceOver: NSKeyValueObservation?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var isFollowing = false
    @ObservationIgnored private var rescue: DistributedWatch?

    private init() {
        rescue = DistributedWatch(AppIdentity.emergencyKeys) { [weak self] info in
            guard let self else { return }
            // An unsolicited notice means the helper started or reread settings. Ask for a fresh, correlated reply.
            guard let token = info["request"] else { refreshEmergency(force: true); return }
            guard request == token, let pid = info["pid"].flatMap(pid_t.init),
                  let helper = NSRunningApplication(processIdentifier: pid), helper.bundleIdentifier == "app.unibar.rescue",
                  let reply = EmergencyShortcut(message: info, expecting: choice) else { return }
            request = nil
            expiry?.cancel()
            responder = helper
            response = reply
        }
    }

    func refreshEmergency(force: Bool = false) {
        if !force, let askedAt, askedAt.duration(to: .now) < .seconds(10), responder?.isTerminated == false { return }
        if force || responder?.isTerminated != false || request != nil { response = nil }
        let token = UUID().uuidString
        request = token
        askedAt = .now
        expiry?.cancel()
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self, request == token else { return }
            request = nil
            response = nil
            responder = nil
        }
        DistributedNotificationCenter.default().postNotificationName(Notification.Name(AppIdentity.emergencyKeys + ".request"),
                                                                      object: nil, userInfo: ["request": token], deliverImmediately: true)
    }

    static func standardDefinitions(app: AppState, launcher: @escaping @MainActor () -> Void,
                                    switcher: @escaping @MainActor () -> Void, keyboard: @escaping @MainActor () -> Void) -> [Definition] {
        let three = controlKey | optionKey | cmdKey, two = controlKey | optionKey
        func snap(_ id: String, _ title: String, _ number: UInt32, _ key: Int, _ zone: SnapZone) -> Definition {
            Definition(id: id, title: title, hotKeyID: number, standard: KeyCombo(keyCode: key, modifiers: two)) { app.snapper.snapFocused(zone) }
        }
        return [
            Definition(id: "launcher", title: "Launcher", hotKeyID: 3,
                       standard: KeyCombo(keyCode: kVK_Space, modifiers: three), action: launcher),
            Definition(id: "switcher", title: "Switch windows", hotKeyID: 4,
                       standard: KeyCombo(keyCode: kVK_Tab, modifiers: optionKey), action: switcher),
            Definition(id: "keyboard", title: "Move the keyboard to the bar", hotKeyID: 5,
                       standard: KeyCombo(keyCode: kVK_ANSI_U, modifiers: three), action: keyboard),
            Definition(id: "needsYou", title: "Go to what needs you", hotKeyID: 6,
                       standard: KeyCombo(keyCode: kVK_ANSI_N, modifiers: three)) { WindowTrip.needsYou(app) },
            snap("snapLeft", "Left Half", 10, kVK_LeftArrow, .left),
            snap("snapRight", "Right Half", 11, kVK_RightArrow, .right),
            snap("snapFill", "Fill", 12, kVK_UpArrow, .fill),
            snap("snapCenter", "Center", 13, kVK_DownArrow, .center),
            Definition(id: "snapUndo", title: "Return to Previous Size", hotKeyID: 14,
                       standard: KeyCombo(keyCode: kVK_ANSI_Z, modifiers: two)) { app.snapper.undo() },
        ]
    }

    func define(_ definitions: [Definition]) {
        self.definitions = definitions
        registered = nil
    }

    /// Registers what the settings say. Later changes of the settings are followed by themselves.
    func apply(settings: SettingsStore) {
        self.settings = settings
        if voiceOver == nil {
            voiceOver = NSWorkspace.shared.observe(\.isVoiceOverEnabled) { [weak self] _, _ in
                Task { @MainActor in self?.register() }
            }
        }
        follow()
        register()
        refreshEmergency(force: true)
    }

    private func follow() {
        guard !isFollowing, let settings else { return }
        isFollowing = true
        withObservationTracking { _ = settings.value } onChange: { [weak self] in
            Task { @MainActor in
                self?.isFollowing = false
                self?.follow()
                self?.register()
            }
        }
    }

    private func register() {
        voiceOverRuns = NSWorkspace.shared.isVoiceOverEnabled
        guard let settings, recording == nil else { return }
        // VoiceOver uses Control-Option itself, so snapping stays out of its way.
        let snapping = settings.value.snapping && !voiceOverRuns
        let wanted = definitions.filter { snapping || !$0.isSnapping }
        let emergency = settings.value.shortcuts[Self.emergencyID] ?? Self.emergencyStandard
        var combos = Dictionary(uniqueKeysWithValues: wanted.map { ($0.id, settings.value.shortcuts[$0.id] ?? $0.standard) })
        combos[Self.emergencyID] = emergency
        guard combos != registered else { return }
        removeAll()
        registered = combos
        var failed: Set<String> = []
        for definition in wanted {
            guard let combo = combos[definition.id], combo != emergency else { failed.insert(definition.id); continue }
            let key = HotKey(id: definition.hotKeyID, action: definition.action)
            if key.register(keyCode: combo.keyCode, modifiers: combo.modifiers) { keys.append(key) } else {
                key.remove()
                failed.insert(definition.id)
            }
        }
        if refused != failed { refused = failed }
    }

    private func removeAll() {
        keys.forEach { $0.remove() }
        keys = []
        registered = nil
    }

    // MARK: Recording

    /// Waits for the next keys. All shortcuts are off meanwhile, so the user can press one that is in use.
    func record(_ id: String) {
        stopRecording()
        removeAll()
        recording = id
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            take(event)
            return nil
        }
    }

    func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard recording != nil else { return }
        recording = nil
        register()
    }

    func reset(_ id: String) {
        settings?.value.shortcuts[id] = nil
    }

    private func take(_ event: NSEvent) {
        guard let id = recording, let settings else { return }
        let modifiers = KeyComboText.modifiers(event.modifierFlags), code = Int(event.keyCode)
        if modifiers == 0 && code == kVK_Escape { stopRecording(); return }
        if modifiers == 0 && code == kVK_Delete { reset(id); stopRecording(); return }
        // Without one of these keys, ordinary typing would trigger the shortcut everywhere.
        let combo = KeyCombo(keyCode: code, modifiers: modifiers)
        guard combo.isRepresentable else { NSSound.beep(); return }
        settings.value.shortcuts[id] = combo
        stopRecording()
    }
}

/// Turns a shortcut into text such as "⌃⌥⌘M", with the letters of the user's own keyboard.
@MainActor enum KeyComboText {
    static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9",
        kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]
    private static let named: [Int: String] = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_Escape: "⎋", kVK_ForwardDelete: "⌦", kVK_Home: "↖",
        kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_DownArrow: "↓", kVK_UpArrow: "↑",
        kVK_ANSI_KeypadEnter: "⌤",
    ]

    static func modifiers(_ flags: NSEvent.ModifierFlags) -> Int {
        (flags.contains(.control) ? controlKey : 0) | (flags.contains(.option) ? optionKey : 0)
            | (flags.contains(.shift) ? shiftKey : 0) | (flags.contains(.command) ? cmdKey : 0)
    }

    static func text(_ combo: KeyCombo) -> String {
        var text = ""
        if combo.modifiers & controlKey != 0 { text += "⌃" }
        if combo.modifiers & optionKey != 0 { text += "⌥" }
        if combo.modifiers & shiftKey != 0 { text += "⇧" }
        if combo.modifiers & cmdKey != 0 { text += "⌘" }
        return text + (named[combo.keyCode] ?? functionKeys[combo.keyCode] ?? letter(combo.keyCode) ?? "Key \(combo.keyCode)")
    }

    /// The same in words, for VoiceOver.
    static func spoken(_ combo: KeyCombo) -> String {
        let words: [(Int, String)] = [(controlKey, "Control"), (optionKey, "Option"), (shiftKey, "Shift"), (cmdKey, "Command")]
        let arrows = [kVK_LeftArrow: "Left Arrow", kVK_RightArrow: "Right Arrow", kVK_UpArrow: "Up Arrow", kVK_DownArrow: "Down Arrow",
                      kVK_Tab: "Tab", kVK_Return: "Return"]
        let key = arrows[combo.keyCode] ?? text(KeyCombo(keyCode: combo.keyCode, modifiers: 0))
        return (words.filter { combo.modifiers & $0.0 != 0 }.map(\.1) + [key]).joined(separator: "-")
    }

    private static func letter(_ code: Int) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes -> OSStatus in
            guard let layout = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return OSStatus(paramErr) }
            return UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: characters, count: length).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text.uppercased()
    }
}

/// One row: the shortcut's name, its keys, and a button that records new ones.
struct ShortcutRow: View {
    let id: String
    let title: String
    let standard: KeyCombo
    let settings: SettingsStore

    var body: some View {
        let center = ShortcutCenter.shared, combo = settings.value.shortcuts[id] ?? standard
        let isRecording = center.recording == id
        let instead = id == ShortcutCenter.emergencyID ? center.emergencyInUse.flatMap { $0 == combo ? nil : $0 } : nil
        let isRefused = center.refused.contains(id) || instead != nil
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                if settings.value.shortcuts[id] != nil {
                    Button { center.reset(id) } label: { Image(systemName: "arrow.uturn.backward") }
                        .buttonStyle(.borderless).help("Restore the default").accessibilityLabel("Restore the default for \(title)")
                }
                Button { if isRecording { center.stopRecording() } else { center.record(id) } } label: {
                    Text(isRecording ? "Press keys…" : KeyComboText.text(combo)).frame(minWidth: 84)
                }
                .accessibilityLabel(title)
                .accessibilityValue(isRecording ? "Press the new keys" : KeyComboText.spoken(combo))
            }
            if isRecording {
                Text("Esc cancels. Delete restores the default.").font(.callout).foregroundStyle(.secondary)
            } else if id == ShortcutCenter.emergencyID && center.emergencyInUse == nil {
                Label("Emergency shortcut: \(center.emergencyStatus)", systemImage: "exclamationmark.triangle").font(.callout)
            } else if isRefused {
                Label("These keys are already in use.\(instead.map { " \(KeyComboText.text($0)) works instead." } ?? "")", systemImage: "exclamationmark.triangle")
                    .font(.callout)
            }
        }
        .onDisappear { if center.recording == id { center.stopRecording() } }
    }
}
