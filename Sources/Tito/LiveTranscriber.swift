import AVFoundation
import CoreMedia
import Speech
import TitoCore

enum TranscriberError: LocalizedError {
    case unavailable
    case localeUnsupported(String)
    case noAudioFormat

    var errorDescription: String? {
        switch self {
        case .unavailable:
            "On-device speech-to-text isn't available on this Mac."
        case .localeUnsupported(let id):
            "On-device speech-to-text doesn't support \(id)."
        case .noAudioFormat:
            "The speech engine didn't offer an audio format to feed it."
        }
    }
}

/// One speech-to-text stream for one speaker, using Apple's on-device SpeechAnalyzer with
/// SpeechTranscriber (see TranscriberEngine for why not DictationTranscriber).
///
/// Audio comes in on a capture thread through `feed`, is converted to the format the
/// engine wants, and is queued. Results come back as `TranscriptUpdate`s on the session clock.
/// Each converted buffer also goes to `record`, which saves the meeting's audio.
final class LiveTranscriber: @unchecked Sendable {
    let speaker: Speaker
    let engine: TranscriberEngine

    private var analyzer: SpeechAnalyzer?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var converter: AVAudioConverter?
    private var analyzerFormat: AVAudioFormat?
    private var clock = SessionClock()
    private var sentFirstBuffer = false
    private var conversionFailures = 0
    /// Gets every buffer exactly as the engine gets it, with its start on the session clock.
    /// Called on the capture thread; the buffer is the callee's to keep.
    private var record: ((AVAudioPCMBuffer, Double) -> Void)?
    /// Guards the capture-thread state (continuation, converter, sentFirstBuffer) against stop(),
    /// which clears it from the main actor while the system audio callback may still be running.
    private let lock = NSLock()

    init(speaker: Speaker, engine: TranscriberEngine = .speech) {
        self.speaker = speaker
        self.engine = engine
    }

    /// The format buffers are converted to (and saved in). Nil before start.
    var format: AVAudioFormat? { lock.withLock { analyzerFormat } }

    func start(
        locale: Locale,
        vocabulary: [String],
        clock: SessionClock,
        record: ((AVAudioPCMBuffer, Double) -> Void)? = nil,
        onUpdate: @escaping @Sendable (TranscriptUpdate) -> Void,
        onEnd: @escaping @Sendable (Error) -> Void
    ) async throws {
        self.clock = clock
        // The room mic is across the room from most voices; the call is close-talk audio.
        let made = engine.make(locale: locale, farField: speaker == .me, live: true)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [made.module]) else {
            throw TranscriberError.noAudioFormat
        }

        let analyzer = SpeechAnalyzer(
            modules: [made.module],
            options: .init(priority: .userInitiated, modelRetention: .processLifetime)
        )
        if !vocabulary.isEmpty {
            let context = AnalysisContext()
            // Names as written and as said: "AcmeCloud" and "Acme Cloud".
            context.contextualStrings[.general] = SpokenVocabulary.expanded(vocabulary)
            try await analyzer.setContext(context)
        }
        try await analyzer.prepareToAnalyze(in: format)

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .unbounded)
        lock.withLock {
            self.continuation = continuation
            self.analyzerFormat = format
            self.record = record
        }
        self.analyzer = analyzer

        let speaker = self.speaker
        resultsTask = Task.detached(priority: .userInitiated) {
            do {
                for try await result in made.results {
                    onUpdate(TranscriptUpdate(
                        speaker: speaker, text: result.text, isFinal: result.isFinal,
                        audioStart: result.start, audioEnd: result.end, receivedAt: clock.now()
                    ))
                }
            } catch {
                AudioLog.note("\(speaker.label): the speech engine stopped with an error: \(error)")
                onEnd(error)
            }
        }

        try await analyzer.start(inputSequence: stream)
    }

    /// Called on the capture thread. Converts synchronously, so the caller's buffer
    /// may be reused as soon as this returns.
    func feed(_ buffer: AVAudioPCMBuffer, hostTime: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        guard let continuation, let analyzerFormat, buffer.frameLength > 0 else { return }
        guard let converted = convert(buffer, to: analyzerFormat) else { return }
        if let record, let copy = copy(converted) { record(copy, clock.seconds(hostTime: hostTime)) }

        if sentFirstBuffer {
            continuation.yield(AnalyzerInput(buffer: converted))
        } else {
            // Pin the stream to the session clock once; after that the engine counts samples.
            sentFirstBuffer = true
            let start = CMTime(seconds: clock.seconds(hostTime: hostTime), preferredTimescale: 48_000)
            continuation.yield(AnalyzerInput(buffer: converted, bufferStartTime: start))
        }
    }

    func stop() async {
        lock.withLock {
            continuation?.finish()
            continuation = nil
            converter = nil
            record = nil
            sentFirstBuffer = false
        }
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        _ = await resultsTask?.value
        resultsTask = nil
        analyzer = nil
    }

    private func convert(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffer.format == format { return copy(buffer) }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            // Mix every channel of a stereo call into the mono the engine takes, not just the left.
            converter?.downmix = true
        }
        guard let converter else { return nil }

        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }

        var supplied = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        if status == .error {
            conversionFailures += 1
            // Logged the first time and then every 500th, so a broken stream can't flood the file.
            if conversionFailures == 1 || conversionFailures % 500 == 0 {
                AudioLog.note("\(speaker.label): audio conversion failed (\(conversionFailures) so far): \(String(describing: error))")
            }
            return nil
        }
        return out.frameLength > 0 ? out : nil
    }

    private func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let out = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return nil }
        out.frameLength = buffer.frameLength
        let src = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffer.audioBufferList))
        let dst = UnsafeMutableAudioBufferListPointer(out.mutableAudioBufferList)
        for (s, d) in zip(src, dst) {
            guard let sp = s.mData, let dp = d.mData else { continue }
            memcpy(dp, sp, Int(min(s.mDataByteSize, d.mDataByteSize)))
        }
        return out
    }
}
