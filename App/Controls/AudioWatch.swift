import AppKit
import CoreAudio

/// Knows which app is playing sound now, through CoreAudio's public list of audio processes. It works for every player and needs
/// no permission, because it only tells who plays and not what.
@MainActor final class AudioWatch {
    private let changed: @MainActor (pid_t?) -> Void
    private let queue = DispatchQueue(label: "app.unibar.audio")
    private var listeners: [(object: AudioObjectID, block: AudioObjectPropertyListenerBlock, selector: AudioObjectPropertySelector)] = []
    private var watched: Set<AudioObjectID> = []
    private var settling: Task<Void, Never>?
    private var last: pid_t?
    private var hasTold = false
    private var isRunning = false

    /// `changed` gets the app that plays, or nil when none does any more.
    init(changed: @escaping @MainActor (pid_t?) -> Void) { self.changed = changed }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        listen(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
        look()
    }

    func stop() {
        isRunning = false
        hasTold = false
        last = nil
        settling?.cancel()
        for entry in listeners {
            var address = Self.address(entry.selector)
            AudioObjectRemovePropertyListenerBlock(entry.object, &address, queue, entry.block)
        }
        listeners = []
        watched = []
    }

    private func listen(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) {
        var address = Self.address(selector)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in Task { @MainActor in self?.look() } }
        if AudioObjectAddPropertyListenerBlock(object, &address, queue, block) == noErr { listeners.append((object, block, selector)) }
    }

    /// Short sounds, such as a notice, are over before this reports them.
    private func look() {
        guard isRunning else { return }
        let processes = Self.processes()
        for object in processes where watched.insert(object).inserted { listen(object, kAudioProcessPropertyIsRunningOutput) }
        let gone = watched.subtracting(processes)
        watched.subtract(gone)
        listeners.removeAll { gone.contains($0.object) }
        settling?.cancel()
        settling = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            let playing = Self.processes().filter { Self.number($0, kAudioProcessPropertyIsRunningOutput) == 1 }
                .compactMap { Self.number($0, kAudioProcessPropertyPID).flatMap { Self.app(pid_t(bitPattern: $0)) } }
            // The app that was playing before keeps its place while it still plays.
            let now = last.flatMap { playing.contains($0) ? $0 : nil } ?? playing.last
            // The first answer always counts: playback can have ended while nobody was watching.
            if now != last || !hasTold { hasTold = true; last = now; changed(now) }
        }
    }

    /// Browsers play through helpers. The user knows only the app they belong to. Apps without a Dock icon, such as an equalizer
    /// that is always running, do not count.
    private static func app(_ pid: pid_t) -> pid_t? {
        for candidate in [pid, PrivateCalls.responsible(for: pid)].compactMap({ $0 }) {
            if let app = NSRunningApplication(processIdentifier: candidate), app.activationPolicy == .regular { return candidate }
        }
        return nil
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func processes() -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyProcessObjectList), size = UInt32(0)
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(system, &address, 0, nil, &size, &list) == noErr ? list : []
    }

    private static func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = address(selector), value = UInt32(0), size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }
}
