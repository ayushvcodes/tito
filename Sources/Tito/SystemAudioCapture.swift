import AVFoundation
import AudioToolbox
import CoreAudio
import TitoCore

enum SystemAudioError: LocalizedError {
    case coreAudio(String, OSStatus)
    case badFormat

    var errorDescription: String? {
        switch self {
        case .coreAudio(let step, let status):
            "Couldn't \(step) (Core Audio error \(status)). If macOS asked for permission to capture audio, allow it in System Settings > Privacy & Security."
        case .badFormat:
            "The meeting audio came in a format Tito can't read."
        }
    }
}

/// Captures everything the Mac plays ("Others"), using a Core Audio process tap
/// (macOS 14.2+). The meeting app's audio is in there; so is any other sound playing.
///
/// How it works: a private tap on all output, wrapped in a private aggregate device,
/// read through an IO callback. Nothing is muted; you still hear the meeting.
final class SystemAudioCapture {
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "tito.system-audio", qos: .userInitiated)
    private var onBuffer: ((AVAudioPCMBuffer, UInt64) -> Void)?
    private var deviceListener: AudioObjectPropertyListenerBlock?
    /// When the tap last delivered audio (silence included), for the audio log.
    let arrivals = AudioArrivals()
    private var outputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    func start(onBuffer: @escaping (AVAudioPCMBuffer, UInt64) -> Void) throws {
        self.onBuffer = onBuffer
        try open()
        // The tap is tied to the output device that was the default at start. When that changes
        // (headphones in, AirPods connect), rebuild on the new one instead of going quiet.
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.rebuildNow("output device changed to \(AudioLog.defaultDeviceName(input: false))")
        }
        deviceListener = listener
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &outputAddress, queue, listener)
    }

    /// Tears the tap down and builds it again on the current output device, at its current
    /// rate. For a device or rate change, and when the session sees no audio arriving.
    func rebuild(reason: String) {
        queue.async { [weak self] in self?.rebuildNow(reason) }
    }

    /// On `queue` only.
    private func rebuildNow(_ reason: String) {
        guard onBuffer != nil else { return }
        AudioLog.note("Call: rebuilding meeting audio capture (\(reason))")
        close()
        do {
            try open()
            AudioLog.note("Call: meeting audio capture rebuilt")
        } catch {
            AudioLog.note("Call: meeting audio capture rebuild FAILED: \(error)")
        }
    }

    func stop() {
        if let deviceListener {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &outputAddress, queue, deviceListener)
        }
        deviceListener = nil
        onBuffer = nil
        close()
    }

    private func open() throws {
        guard let onBuffer else { return }
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.name = "Tito meeting audio"
        description.muteBehavior = .unmuted
        description.isPrivate = true

        var tap = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(description, &tap), "create the audio tap")
        tapID = tap

        let outputUID = try Self.defaultOutputDeviceUID()
        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Tito tap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        var aggregate = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &aggregate), "create the capture device")
        aggregateID = aggregate

        var streamDescription = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        try check(AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &streamDescription), "read the tap's audio format")
        // The tap reports 48 kHz even when the device runs slower. A Bluetooth headset in call mode
        // runs at 16 kHz (1 Dec, WH-1000XM4 with Slack): buffers labelled 48 kHz then held a third
        // of the time they claimed, the call came out three times too fast, and nothing was
        // transcribed. Label the audio with the rate the device actually runs at.
        if let deviceRate = Self.nominalRate(aggregateID), deviceRate > 0, deviceRate != streamDescription.mSampleRate {
            AudioLog.note("Call: the tap says \(Int(streamDescription.mSampleRate)) Hz but the device runs at \(Int(deviceRate)) Hz; using \(Int(deviceRate)) Hz")
            streamDescription.mSampleRate = deviceRate
        }
        builtRate = streamDescription.mSampleRate
        guard let format = AVAudioFormat(streamDescription: &streamDescription) else { throw SystemAudioError.badFormat }
        watchRate()

        // With echo cancellation on, the speakers add their own input buffer ahead of the tap's;
        // take only the tap's (see TapBuffers). The layout is logged once per start.
        let tapChannels = streamDescription.mChannelsPerFrame
        var logged = false
        let arrivals = self.arrivals
        AudioLog.note("Call: tapping the Mac's output on \(AudioLog.defaultDeviceName(input: false)), \(Int(format.sampleRate)) Hz, \(tapChannels) channel(s)")
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { _, inputData, inputTime, _, _ in
            arrivals.mark()
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
            let channels = buffers.map(\.mNumberChannels)
            let index = TapBuffers.pick(channelsPerBuffer: channels, tapChannels: tapChannels)
            if !logged {
                logged = true
                AudioLog.note("Call: audio arrives as \(channels.count) buffer(s) with channels \(channels); tap has \(tapChannels); using \(index.map { "buffer \($0)" } ?? "none")")
            }
            guard let index else { return }
            var single = AudioBufferList(mNumberBuffers: 1, mBuffers: buffers[index])
            withUnsafeMutablePointer(to: &single) { list in
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: list, deallocator: nil) else { return }
                onBuffer(buffer, inputTime.pointee.mHostTime)  // synchronous: callers copy before returning
            }
        }, "attach to the capture device")
        try check(AudioDeviceStart(aggregateID, procID), "start capturing meeting audio")
    }

    // MARK: - The device's rate

    private var rateListeners: [(AudioObjectID, AudioObjectPropertyListenerBlock)] = []
    /// The rate the running capture was built for; a rate notice that matches it is ignored,
    /// so a new capture settling down can't set off another rebuild.
    private var builtRate: Double = 0
    private var rateAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyNominalSampleRate,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    /// Rebuilds when the capture device or the output device changes rate: a headset enters or
    /// leaves call mode when a call app starts or stops using its microphone.
    private func watchRate() {
        let devices = [aggregateID, Self.defaultOutputDeviceID()].compactMap { $0 }.filter { $0 != kAudioObjectUnknown }
        for device in devices {
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                guard let self, let now = Self.nominalRate(self.aggregateID), now != self.builtRate else { return }
                self.rebuildNow("the device's sample rate changed from \(Int(self.builtRate)) to \(Int(now)) Hz")
            }
            if AudioObjectAddPropertyListenerBlock(device, &rateAddress, queue, listener) == noErr {
                rateListeners.append((device, listener))
            }
        }
    }

    private func unwatchRate() {
        for (device, listener) in rateListeners {
            AudioObjectRemovePropertyListenerBlock(device, &rateAddress, queue, listener)
        }
        rateListeners = []
    }

    static func nominalRate(_ device: AudioObjectID) -> Double? {
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) == noErr ? rate : nil
    }

    private static func defaultOutputDeviceID() -> AudioObjectID? {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr ? id : nil
    }

    private func close() {
        unwatchRate()
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
        }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    private func check(_ status: OSStatus, _ step: String) throws {
        guard status == noErr else {
            close()
            throw SystemAudioError.coreAudio(step, status)
        }
    }

    private static func defaultOutputDeviceUID() throws -> String {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        guard status == noErr else { throw SystemAudioError.coreAudio("find the output device", status) }

        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        address.mSelector = kAudioDevicePropertyDeviceUID
        status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &uid)
        guard status == noErr, let uid else { throw SystemAudioError.coreAudio("read the output device's ID", status) }
        return uid.takeRetainedValue() as String
    }
}
