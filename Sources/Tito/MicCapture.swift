import AVFoundation
import TitoCore

/// Captures the microphone ("Room").
///
/// Echo: on laptop speakers the mic also hears the call, so other people's words came back a
/// second time as Room, garbled (26 Nov review). With echo cancellation on (the default),
/// Apple's voice processing removes what the Mac plays from the mic, and suppresses noise.
/// Device changes: plugging in AirPods, or a call app switching a headset into call mode, stops
/// the audio engine; it restarts itself on the new device instead of going silent.
/// @unchecked Sendable: its state changes only on the main thread (start, stop, device-change
/// restarts); the audio tap only reads onBuffer.
final class MicCapture: @unchecked Sendable {
    /// Replaced on every restart: after a device change, restarting the same engine reported
    /// "running" but delivered no audio (1 Dec, headset removed mid-call).
    private var engine = AVAudioEngine()
    private var onBuffer: ((AVAudioPCMBuffer, UInt64) -> Void)?
    private var echoCancellation = true
    private var observer: NSObjectProtocol?
    /// Whether echo cancellation is actually running (it can fail to start on some devices).
    private(set) var cancellingEcho = false
    /// When the microphone last delivered audio, so a silent failure shows up in the audio log.
    let arrivals = AudioArrivals()
    /// A storm of reconfigurations rebuilt the microphone 517 times in a minute on a Bluetooth
    /// headset (21 Dec): past 5 in 10 s, the next rebuild waits 3 s and stands for all of them.
    private var limiter = RebuildLimiter()
    private var rebuildWaiting = false

    static func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    func start(echoCancellation: Bool = true, onBuffer: @escaping (AVAudioPCMBuffer, UInt64) -> Void) throws {
        self.onBuffer = onBuffer
        self.echoCancellation = echoCancellation
        try run()
    }

    func stop() {
        unwatch()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        onBuffer = nil
    }

    /// Throws the engine away and starts a new one on the current input device. For a device
    /// change, and when the session sees no audio arriving. Main thread only.
    func rebuild(reason: String) {
        guard onBuffer != nil else { return }
        guard limiter.allow(now: Date().timeIntervalSince1970) else {
            guard !rebuildWaiting else { return }
            rebuildWaiting = true
            AudioLog.note("Room: the audio keeps reconfiguring; rebuilding the microphone once, in 3 s")
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.rebuildWaiting = false
                self?.rebuildNow(reason: reason)
            }
            return
        }
        rebuildNow(reason: reason)
    }

    private func rebuildNow(reason: String) {
        guard onBuffer != nil else { return }
        AudioLog.note("Room: rebuilding the microphone (\(reason))")
        unwatch()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engine = AVAudioEngine()
        do {
            try run()
        } catch {
            // Before 1 Dec a failed restart was thrown away (try?), and the microphone stopped silently.
            AudioLog.note("Room: microphone rebuild FAILED: \(error)")
        }
    }

    private func watch() {
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.rebuild(reason: "audio configuration changed, input now \(AudioLog.defaultDeviceName(input: true))")
            }
        }
    }

    private func unwatch() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    private func run() throws {
        let input = engine.inputNode
        cancellingEcho = false
        let route = AudioRoute.current()
        let echo = EchoPolicy.decide(requested: echoCancellation, input: route.input, output: route.output,
                                     outputIsHeadphones: route.outputIsHeadphones)
        if echoCancellation && !echo.on {
            AudioLog.note("Room: echo cancellation off: \(echo.why ?? "")")
        }
        if echo.on {
            do {
                try input.setVoiceProcessingEnabled(true)
                // Keep the call at its normal volume: voice processing lowers other apps' audio by default.
                input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
                cancellingEcho = true
            } catch {
                AudioLog.note("Room: echo cancellation unavailable, using the plain mic: \(error)")
            }
        }
        let format = input.outputFormat(forBus: 0)
        AudioLog.note("Room: starting the microphone on \(AudioLog.defaultDeviceName(input: true)), \(Int(format.sampleRate)) Hz, \(format.channelCount) channel(s), echo cancellation \(cancellingEcho ? "on" : "off")")
        let arrivals = self.arrivals
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, time in
            arrivals.mark()
            guard let onBuffer = self?.onBuffer else { return }
            // With voice processing, channel 0 is the cleaned voice; other channels aren't speech.
            onBuffer(buffer.format.channelCount > 1 ? Self.firstChannel(of: buffer) ?? buffer : buffer, time.hostTime)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            AudioLog.note("Room: the microphone engine wouldn't start: \(error)")
            throw error
        }
        AudioLog.note("Room: microphone running")
        watch()
    }

    private static func firstChannel(of buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let source = buffer.floatChannelData?[0],
              let mono = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: 1),
              let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength),
              let dest = out.floatChannelData?[0] else { return nil }
        out.frameLength = buffer.frameLength
        dest.update(from: source, count: Int(buffer.frameLength))
        return out
    }
}
