import CoreAudio
import TitoCore

/// Where sound goes in and out right now, from Core Audio, for EchoPolicy (21 Dec).
enum AudioRoute {
    static func current() -> (input: AudioTransport, output: AudioTransport, outputIsHeadphones: Bool) {
        let input = defaultDevice(input: true), output = defaultDevice(input: false)
        return (transport(input), transport(output), output.map(isHeadphoneJack) ?? false)
    }

    private static func defaultDevice(input: Bool) -> AudioObjectID? {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    private static func transport(_ id: AudioObjectID?) -> AudioTransport {
        guard let id else { return .other }
        var type: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &type) == noErr else { return .other }
        switch type {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return .bluetooth
        case kAudioDeviceTransportTypeBuiltIn: return .builtIn
        default: return .other
        }
    }

    /// The Mac's own output playing through its headphone jack ('hdpn'), not its speakers.
    private static func isHeadphoneJack(_ id: AudioObjectID) -> Bool {
        var source: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDataSource,
                                                 mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &source) == noErr else { return false }
        return source == 0x6864_706E  // 'hdpn'
    }
}
