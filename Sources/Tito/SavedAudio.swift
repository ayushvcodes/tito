import AVFoundation
import Foundation
import Speech
import TitoCore

/// Transcribing a meeting again from its saved audio (see MeetingAudioFolder).
///
/// Used by "Transcribe again" on a saved meeting, and by `Tito --compare`. Unlike live
/// listening, the engine gets each stream whole, so it settles text with all the audio around it,
/// and the names known now (Settings, GitHub) apply to meetings recorded before they were added.
enum SavedAudio {
    /// One stream of saved audio, as settled results on that file's own clock.
    static func transcribe(_ url: URL, engine: TranscriberEngine, farField: Bool, vocabulary: [String]) async throws -> [TranscriberEngine.Result] {
        let locale = try await engine.prepare(locale: Locale(identifier: "en-US")) { print($0) }
        let made = engine.make(locale: locale, farField: farField, live: false)
        let context = AnalysisContext()
        context.contextualStrings[.general] = SpokenVocabulary.expanded(vocabulary)
        let collect = Task { () -> [TranscriberEngine.Result] in
            var lines: [TranscriberEngine.Result] = []
            for try await result in made.results where result.isFinal && !result.text.isEmpty { lines.append(result) }
            return lines
        }
        let file = try AVAudioFile(forReading: url)
        let analyzer = SpeechAnalyzer(modules: [made.module])
        try await analyzer.setContext(context)
        try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
        return try await collect.value
    }

    /// Where a stream's audio starts on the meeting clock (written next to it when recorded).
    static func startSeconds(_ audio: URL) -> Double {
        let json = audio.deletingPathExtension().appendingPathExtension("json")
        guard let data = try? Data(contentsOf: json),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Double] else { return 0 }
        return object["startSeconds"] ?? 0
    }

    /// Both streams of a meeting as transcript lines on the meeting clock, in order, cleaned the
    /// way live text is (fillers out, spoken names back to written ones).
    static func lines(meeting: UUID, folder: MeetingAudioFolder, vocabulary: [String]) async throws -> [MeetingLine] {
        var lines: [MeetingLine] = []
        for speaker in Speaker.allCases {
            let url = folder.file(meeting, speaker)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let offset = startSeconds(url)
            for result in try await transcribe(url, engine: .speech, farField: speaker == .me, vocabulary: vocabulary) {
                let text = SpokenVocabulary.correct(FillerWords.strip(result.text), terms: vocabulary)
                guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                lines.append(MeetingLine(speaker: speaker, start: result.start + offset, end: result.end + offset, text: text))
            }
        }
        return lines.sorted { $0.start < $1.start }
    }
}
