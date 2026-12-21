import AudioToolbox
import CoreAudio
import Foundation

/// The Mac's microphone input volume and speaker output volume, as Control Center sets them.
/// Follows the default devices, and changes made elsewhere (keyboard keys, Control Center).
/// A value is nil when the device has no settable volume (some USB mics, HDMI outputs), or when
/// macOS refuses the change; the controls then offer Sound settings instead.
@MainActor
final class SystemVolume: ObservableObject {
    @Published private(set) var input: Float?
    @Published private(set) var output: Float?
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var watchedDevices: [AudioObjectID] = []

    init() {
        let system = AudioObjectID(kAudioObjectSystemObject)
        for selector in [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice] {
            listen(system, selector: selector, scope: kAudioObjectPropertyScopeGlobal)
        }
        refresh()
    }

    func setInput(_ value: Float) { set(value, scope: kAudioDevicePropertyScopeInput) }
    func setOutput(_ value: Float) { set(value, scope: kAudioDevicePropertyScopeOutput) }

    // MARK: - Core Audio

    private func refresh() {
        let inputDevice = Self.defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
        let outputDevice = Self.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
        input = inputDevice.flatMap { Self.volume($0, scope: kAudioDevicePropertyScopeInput) }
        output = outputDevice.flatMap { Self.volume($0, scope: kAudioDevicePropertyScopeOutput) }
        // Watch the current devices' volumes, so keyboard keys and Control Center show here too.
        for device in [inputDevice, outputDevice].compactMap({ $0 }) where !watchedDevices.contains(device) {
            watchedDevices.append(device)
            for scope in [kAudioDevicePropertyScopeInput, kAudioDevicePropertyScopeOutput] {
                for element in Self.volumeElements(device, scope: scope) {
                    listen(device, selector: kAudioDevicePropertyVolumeScalar, scope: scope, element: element)
                }
            }
        }
    }

    private func set(_ value: Float, scope: AudioObjectPropertyScope) {
        let selector = scope == kAudioDevicePropertyScopeInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice
        guard let device = Self.defaultDevice(selector) else { return }
        var v = max(0, min(1, value))
        var any = false
        for element in Self.volumeElements(device, scope: scope) {
            var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: scope, mElement: element)
            if AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr { any = true }
        }
        if !any { NSLog("Tito: couldn't set the \(scope == kAudioDevicePropertyScopeInput ? "microphone" : "speaker") volume") }
        refresh()
    }

    private func listen(_ object: AudioObjectID, selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope,
                        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.refresh() }
        }
        if AudioObjectAddPropertyListenerBlock(object, &address, DispatchQueue.main, block) == noErr {
            listeners.append((object, address, block))
        }
    }

    private static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioObjectID? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        return device
    }

    /// The elements that carry a settable volume: the main element, or else channels 1 and 2.
    private static func volumeElements(_ device: AudioObjectID, scope: AudioObjectPropertyScope) -> [AudioObjectPropertyElement] {
        func settable(_ element: AudioObjectPropertyElement) -> Bool {
            var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: scope, mElement: element)
            var ok: DarwinBoolean = false
            return AudioObjectHasProperty(device, &address) && AudioObjectIsPropertySettable(device, &address, &ok) == noErr && ok.boolValue
        }
        if settable(kAudioObjectPropertyElementMain) { return [kAudioObjectPropertyElementMain] }
        return [1, 2].filter(settable)
    }

    private static func volume(_ device: AudioObjectID, scope: AudioObjectPropertyScope) -> Float? {
        let elements = volumeElements(device, scope: scope)
        guard !elements.isEmpty else { return nil }
        let values: [Float] = elements.compactMap { element in
            var value = Float32(0)
            var size = UInt32(MemoryLayout<Float32>.size)
            var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: scope, mElement: element)
            return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
        }
        return values.isEmpty ? nil : values.reduce(0, +) / Float(values.count)
    }
}
