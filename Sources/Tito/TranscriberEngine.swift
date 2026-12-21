import AVFoundation
import CoreMedia
import Speech

/// Apple's two on-device speech engines, behind one shape.
///
/// Tito uses `speech` (SpeechTranscriber). `dictation` (DictationTranscriber) was tried on 27 Nov
/// because it reads vocabulary hints, and dropped on the same day after a test on 10 real
/// meetings (412 minutes of Voice Memos recordings): it wrote 30,640 words where SpeechTranscriber
/// and Voice Memos' own transcript wrote about 48,700, garbled much of the rest (one word repeated four
/// times in a row), put lines at the wrong times, and its far-field hint and
/// long-recording preset changed nothing. SpeechTranscriber matched Voice Memos on 89% of words.
/// It ignores the hints (the name list made no difference), so names are fixed after
/// transcription instead. `dictation` stays for `Tito --compare`, to test again on new macOS.
enum TranscriberEngine: String, CaseIterable, Sendable {
    case dictation, speech

    var label: String { self == .dictation ? "DictationTranscriber" : "SpeechTranscriber" }

    /// One result, as Tito needs it.
    struct Result: Sendable {
        let text: String
        let isFinal: Bool
        let start: Double
        let end: Double
    }

    /// A module to give a SpeechAnalyzer, and its results.
    struct Module {
        let module: any SpeechModule
        let results: AsyncThrowingStream<Result, Error>
    }

    /// - farField: the speaker is across the room from the mic (the Room stream).
    /// - live: report unfinished (volatile) text as it comes, for the live view.
    func make(locale: Locale, farField: Bool, live: Bool) -> Module {
        switch self {
        case .dictation:
            let transcriber = DictationTranscriber(
                locale: locale,
                contentHints: farField ? [.farField] : [],
                transcriptionOptions: [.punctuation],
                reportingOptions: live ? [.volatileResults] : [],
                attributeOptions: [.audioTimeRange, .transcriptionConfidence]
            )
            return Module(module: transcriber, results: Self.stream(transcriber.results) {
                Result(text: String($0.text.characters), isFinal: $0.isFinal,
                       start: $0.range.start.seconds, end: $0.range.end.seconds)
            })
        case .speech:
            let transcriber = SpeechTranscriber(
                locale: locale, transcriptionOptions: [],
                // Not .fastResults: Apple trades accuracy for speed there (26 Nov review).
                reportingOptions: live ? [.volatileResults] : [],
                attributeOptions: [.audioTimeRange, .transcriptionConfidence]
            )
            return Module(module: transcriber, results: Self.stream(transcriber.results) {
                Result(text: String($0.text.characters), isFinal: $0.isFinal,
                       start: $0.range.start.seconds, end: $0.range.end.seconds)
            })
        }
    }

    /// Finds the supported locale and makes sure its model is on the Mac (macOS downloads it).
    func prepare(locale requested: Locale, status: @escaping @Sendable (String) -> Void) async throws -> Locale {
        let supported: Locale?
        switch self {
        case .dictation: supported = await DictationTranscriber.supportedLocale(equivalentTo: requested)
        case .speech:
            guard SpeechTranscriber.isAvailable else { throw TranscriberError.unavailable }
            supported = await SpeechTranscriber.supportedLocale(equivalentTo: requested)
        }
        guard let locale = supported else { throw TranscriberError.localeUnsupported(requested.identifier) }
        let probe = make(locale: locale, farField: false, live: false).module
        // Ask for an install only when the model isn't on the Mac: the request comes back even
        // when it is, and "Getting the model (one time)" showed on every run (27 Nov).
        if await AssetInventory.status(forModules: [probe]) != .installed,
           let request = try await AssetInventory.assetInstallationRequest(supporting: [probe]) {
            status("Getting the \(locale.identifier) speech model from macOS (one time)…")
            try await request.downloadAndInstall()
        }
        return locale
    }

    private static func stream<S: AsyncSequence & Sendable>(
        _ results: S, _ map: @escaping @Sendable (S.Element) -> Result
    ) -> AsyncThrowingStream<Result, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await result in results { continuation.yield(map(result)) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
