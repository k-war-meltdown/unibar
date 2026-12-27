import AppKit
import CoreAudio
import Observation

/// Called by macOS on its own thread whenever something about sound changes.
private func soundChanged(_ object: AudioObjectID, _ count: UInt32, _ places: UnsafePointer<AudioObjectPropertyAddress>,
                          _ info: UnsafeMutableRawPointer?) -> OSStatus {
    guard let info else { return noErr }
    let store = Unmanaged<SoundStore>.fromOpaque(info).takeUnretainedValue()
    let isInput = UnsafeBufferPointer(start: places, count: Int(count)).contains { $0.mScope == kAudioDevicePropertyScopeInput }
    Task { @MainActor in
        if object == kAudioObjectSystemObject { store.readDevices() } else {
            if object == store.output { store.readLevel() }
            if object == store.input, isInput { store.readInput() }
        }
    }
    return noErr
}

/// Volume, mute, outputs and inputs, always as they are now.
@MainActor @Observable final class SoundStore {
    private(set) var volume: Float?         // nil when the output sets its own volume
    private(set) var inputLevel: Float?
    private(set) var problem: String?
    private(set) var isMuted = false
    private(set) var canMute = false
    private(set) var outputs: [AudioDevice] = []
    private(set) var inputs: [AudioDevice] = []
    private(set) var output = AudioDeviceID(0)
    private(set) var input = AudioDeviceID(0)
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var watched: AudioDeviceID?
    @ObservationIgnored private var watchedInput: AudioDeviceID?
    @ObservationIgnored private var scrolled: CGFloat = 0

    private var info: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        SoundControl.watchDevices(soundChanged, info, on: true)
        readDevices()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        SoundControl.watchDevices(soundChanged, info, on: false)
        if let watched { SoundControl.watchLevel(of: watched, soundChanged, info, on: false) }
        if let watchedInput { SoundControl.watchInput(watchedInput, soundChanged, info, on: false) }
        watchedInput = nil
        watched = nil
        problem = nil
    }

    fileprivate func readDevices() {
        guard isRunning else { return }
        let new = (SoundControl.devices(forInput: false), SoundControl.devices(forInput: true), SoundControl.output, SoundControl.input)
        if new.0 != outputs { outputs = new.0 }
        if new.1 != inputs { inputs = new.1 }
        if new.2 != output || new.3 != input { problem = nil }
        if new.2 != output { output = new.2; scrolled = 0 }
        if new.3 != input { input = new.3 }
        if watched != output {
            if let watched { SoundControl.watchLevel(of: watched, soundChanged, info, on: false) }
            SoundControl.watchLevel(of: output, soundChanged, info, on: true)
            watched = output
        }
        if watchedInput != input {
            if let watchedInput { SoundControl.watchInput(watchedInput, soundChanged, info, on: false) }
            SoundControl.watchInput(input, soundChanged, info, on: true)
            watchedInput = input
        }
        readLevel()
        readInput()
    }

    fileprivate func readInput() {
        guard isRunning else { return }
        let level = SoundControl.level(of: input, forInput: true)
        if level != inputLevel { inputLevel = level }
    }

    fileprivate func readLevel() {
        guard isRunning else { return }
        let level = SoundControl.level(of: output, forInput: false), muted = SoundControl.isMuted(output), mutable = SoundControl.canMute(output)
        if level != volume { volume = level }
        if muted != isMuted { isMuted = muted }
        if mutable != canMute { canMute = mutable }
    }

    func setVolume(_ level: Float) {
        guard let old = volume, level.isFinite else { return }
        guard SoundControl.output == output else { readDevices(); return }
        let new = min(max(level, 0), 1)
        guard SoundControl.setLevel(new, on: output, forInput: false) else { failed("Couldn’t change the output volume."); return }
        problem = nil
        volume = new
        if isMuted, new > old { setMuted(false) }
    }

    func setInputLevel(_ level: Float) {
        guard inputLevel != nil, level.isFinite else { return }
        guard SoundControl.input == input else { readDevices(); return }
        let new = min(max(level, 0), 1)
        guard SoundControl.setLevel(new, on: input, forInput: true) else { failed("Couldn’t change the input volume."); return }
        problem = nil
        inputLevel = new
    }

    func setMuted(_ muted: Bool) {
        guard canMute else { return }
        guard SoundControl.output == output else { readDevices(); return }
        guard SoundControl.setMuted(muted, on: output) else { failed("Couldn’t change mute on this output."); return }
        problem = nil
        isMuted = muted
    }

    func choose(_ device: AudioDevice, forInput: Bool) {
        guard SoundControl.choose(device.id, forInput: forInput) else { failed("Couldn’t switch to \(device.name)."); return }
        problem = nil
    }

    private func failed(_ message: String) {
        readDevices()
        problem = message
    }

    /// Scrolling up is louder, one sixteenth at a time, whichever way the user's scrolling runs.
    func scroll(_ distance: CGFloat) {
        guard let volume else { return }
        let event = NSApp.currentEvent.flatMap { $0.type == .scrollWheel ? $0 : nil }
        if let event, !event.momentumPhase.isEmpty { return }
        let up = event?.isDirectionInvertedFromDevice == true ? -distance : distance
        if event?.hasPreciseScrollingDeltas == true {
            if event?.phase == .began { scrolled = 0 }
            scrolled += up
            let steps = (scrolled / 12).rounded(.towardZero)
            guard steps != 0 else { return }
            scrolled -= steps * 12
            setVolume(volume + Float(steps) / 16)
        } else if up != 0 { setVolume(volume + (up > 0 ? 1 : -1) / 16) }
    }

    func step(up: Bool) { if let volume { setVolume(volume + (up ? 1 : -1) / 16) } }

    var symbol: String {
        if isMuted || volume == 0 { return "speaker.slash.fill" }
        guard let volume else { return "speaker.wave.2.fill" }
        return volume < 0.34 ? "speaker.wave.1.fill" : volume < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    var text: String {
        if output == kAudioObjectUnknown { return "No audio output" }
        if isMuted { return "Muted" }
        return volume.map { "\(Int(($0 * 100).rounded()))%" } ?? "This output sets its own volume"
    }
}
