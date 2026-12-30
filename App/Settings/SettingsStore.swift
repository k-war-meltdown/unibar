import Foundation
import Observation
import UniBarCore

/// Holds the user's settings and saves every change.
@MainActor @Observable final class SettingsStore {
    static let changed = Notification.Name("app.unibar.settings")
    @ObservationIgnored private let file: SettingsFile
    @ObservationIgnored private let canSave: Bool
    private(set) var warning: String?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var suspended = false

    var value: UniBarSettings {
        didSet {
            guard canSave, !suspended, value != oldValue else { return }
            saving?.cancel()
            saving = Task {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { saveNow() }
            }
        }
    }

    init(file: SettingsFile = .standard) {
        self.file = file
        do {
            value = try file.loadForEditing()
            canSave = true
        } catch {
            value = UniBarSettings()
            canSave = false
            warning = "Couldn’t read settings. Changes won’t be saved until you reopen UniBar."
            NSLog("UniBar: settings could not be read: %@", error.localizedDescription)
        }
    }

    /// During removal neither a delayed write nor the termination callback may recreate the settings folder.
    func suspendSaving() {
        suspended = true
        saving?.cancel()
        saving = nil
    }

    func resumeSaving() {
        suspended = false
        saveNow()
    }

    func saveNow() {
        guard canSave, !suspended else { return }
        do {
            try file.save(value)
            warning = nil
        } catch {
            warning = "Couldn’t save your changes. Check access to the UniBar settings folder."
            NSLog("UniBar: settings could not be saved: %@", error.localizedDescription)
            return
        }
        DistributedNotificationCenter.default().postNotificationName(Self.changed, object: nil, deliverImmediately: true)
    }

    var metrics: Metrics {
        Metrics(size: value.size, roundness: value.touchesEdges ? 0.4 : value.roundness,
                isSolid: BarStyle.isSolid(background: value.background, material: value.material))
    }

    func toggle(_ id: String, in path: WritableKeyPath<UniBarSettings, [String]>) {
        if let i = value[keyPath: path].firstIndex(of: id) { value[keyPath: path].remove(at: i) } else { value[keyPath: path].append(id) }
    }
}
