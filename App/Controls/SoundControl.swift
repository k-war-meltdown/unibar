import AudioToolbox
import CoreAudio

/// Volume and mute of the current output.
enum SoundControl {
    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static var output: AudioDeviceID {
        var place = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        var id = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &place, 0, nil, &size, &id)
        return id
    }

    private static func levelAddress(forInput: Bool) -> AudioObjectPropertyAddress {
        address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                forInput ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput)
    }

    private static func writable(_ device: AudioDeviceID, _ place: inout AudioObjectPropertyAddress) -> Bool {
        var settable = DarwinBoolean(false)
        guard device != kAudioObjectUnknown, AudioObjectHasProperty(device, &place) else { return false }
        return AudioObjectIsPropertySettable(device, &place, &settable) == noErr && settable.boolValue
    }

    /// Some displays report a volume even though only their physical buttons can change it.
    static func level(of device: AudioDeviceID, forInput: Bool) -> Float? {
        var place = levelAddress(forInput: forInput)
        var value = Float(0), size = UInt32(MemoryLayout<Float>.size)
        guard writable(device, &place), AudioObjectGetPropertyData(device, &place, 0, nil, &size, &value) == noErr,
              value.isFinite else { return nil }
        return min(max(value, 0), 1)
    }

    static func setLevel(_ value: Float, on device: AudioDeviceID, forInput: Bool) -> Bool {
        var place = levelAddress(forInput: forInput), value = value
        return AudioObjectSetPropertyData(device, &place, 0, nil, UInt32(MemoryLayout<Float>.size), &value) == noErr
    }

    // MARK: Mute

    static func canMute(_ device: AudioDeviceID) -> Bool {
        var place = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        return writable(device, &place)
    }

    static func isMuted(_ device: AudioDeviceID) -> Bool {
        device != kAudioObjectUnknown && number(device, kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput) == 1
    }

    static func setMuted(_ muted: Bool, on device: AudioDeviceID) -> Bool {
        var place = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput), value: UInt32 = muted ? 1 : 0
        return AudioObjectSetPropertyData(device, &place, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    // MARK: Devices

    static var input: AudioDeviceID {
        number(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal) ?? 0
    }

    static func choose(_ device: AudioDeviceID, forInput: Bool) -> Bool {
        var place = address(forInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
                            kAudioObjectPropertyScopeGlobal)
        var id = device
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &place, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id) == noErr
    }

    static func devices(forInput: Bool) -> [AudioDevice] {
        var place = address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal), size = UInt32(0)
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &place, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &place, 0, nil, &size, &ids) == noErr else { return [] }
        let scope = forInput ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput
        return ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.size).compactMap { id in
            var streams = address(kAudioDevicePropertyStreams, scope), streamSize = UInt32(0)
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr, streamSize > 0,
                  number(id, kAudioDevicePropertyIsHidden, kAudioObjectPropertyScopeGlobal) != 1 else { return nil }
            return AudioDevice(id: id, name: name(id), symbol: symbol(id, forInput: forInput))
        }
    }

    private static func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32? {
        var place = address(selector, scope), value = UInt32(0), size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &place, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func name(_ device: AudioDeviceID) -> String {
        var place = address(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal)
        var text: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &place, 0, nil, &size, &text) == noErr, let text else { return "Unknown device" }
        return text.takeRetainedValue() as String
    }

    private static func symbol(_ device: AudioDeviceID, forInput: Bool) -> String {
        if forInput { return "mic" }
        switch number(device, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal) {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        default: return "hifispeaker"
        }
    }

    // MARK: Changes

    /// Tells `changed` about devices coming, going and being chosen. `on: false` stops it again.
    static func watchDevices(_ changed: AudioObjectPropertyListenerProc, _ info: UnsafeMutableRawPointer, on: Bool) {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice] {
            watch(AudioObjectID(kAudioObjectSystemObject), address(selector, kAudioObjectPropertyScopeGlobal), changed, info, on)
        }
    }

    static func watchInput(_ device: AudioDeviceID, _ changed: AudioObjectPropertyListenerProc, _ info: UnsafeMutableRawPointer, on: Bool) {
        watch(device, levelAddress(forInput: true), changed, info, on)
    }

    /// Tells `changed` about the volume and mute of one output.
    static func watchLevel(of device: AudioDeviceID, _ changed: AudioObjectPropertyListenerProc, _ info: UnsafeMutableRawPointer, on: Bool) {
        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
            watch(device, address(selector, kAudioDevicePropertyScopeOutput), changed, info, on)
        }
    }

    private static func watch(_ object: AudioObjectID, _ place: AudioObjectPropertyAddress, _ changed: AudioObjectPropertyListenerProc,
                              _ info: UnsafeMutableRawPointer, _ on: Bool) {
        guard object != kAudioObjectUnknown else { return }
        var place = place
        if on { AudioObjectAddPropertyListener(object, &place, changed, info) } else {
            AudioObjectRemovePropertyListener(object, &place, changed, info)
        }
    }
}

/// One speaker, display, headset or microphone.
struct AudioDevice: Identifiable, Equatable, Sendable {
    var id: AudioDeviceID
    var name: String
    var symbol: String
}
