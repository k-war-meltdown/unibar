import Foundation
import Observation
import UniBarCore

/// Holds the user's settings and saves every change.
@MainActor @Observable final class SettingsStore {
    static let changed = Notification.Name("app.unibar.settings")
    @ObservationIgnored private let file = SettingsFile.standard
    @ObservationIgnored private var saving: Task<Void, Never>?

    var value: UniBarSettings {
        didSet {
            guard value != oldValue else { return }
            saving?.cancel()
            saving = Task {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { saveNow() }
            }
        }
    }

    init() { value = SettingsFile.standard.load() }

    func saveNow() {
        do { try file.save(value) } catch { NSLog("UniBar: settings could not be saved: %@", error.localizedDescription) }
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
