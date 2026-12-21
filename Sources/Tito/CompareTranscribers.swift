import AVFoundation
import Foundation
import Speech
import TitoCore

/// Starts the app, or runs `Tito --compare <meeting id>` and exits.
@main
enum TitoMain {
    static func main() {
        let args = CommandLine.arguments
        guard let flag = args.firstIndex(of: "--compare") else { return TitoApp.main() }
        guard args.count > flag + 1, let id = UUID(uuidString: args[flag + 1]) else {
            print("Usage: Tito --compare <meeting id> [--names \"Priya, Acme Corp\"]")
            exit(2)
        }
        let extra = args.firstIndex(of: "--names").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? ""
        let done = DispatchSemaphore(value: 0)
        var code: Int32 = 0
        Task.detached {
            do {
                let url = try await CompareTranscribers.run(meeting: id, extraNames: extra)
                print("Wrote \(url.path)")
                NSLog("Tito: compare wrote \(url.path)")
            } catch {
                print("Compare failed: \(error.localizedDescription)")
                code = 1
            }
            done.signal()
        }
        done.wait()
        exit(code)
    }
}

/// Runs a saved meeting's audio through both of Apple's engines with the same names, and
/// writes the two transcripts side by side with how often each name came out.
///
/// This is the test from the 26 Nov research: does DictationTranscriber get names right where
/// SpeechTranscriber didn't, without garbling the rest? It uses real meetings, so there's
/// nothing to stage. Output: Documents/Comparisons/<meeting>-<time>.md in Tito's container.
enum CompareTranscribers {
    enum Problem: LocalizedError {
        case noAudio(UUID)
        var errorDescription: String? {
            if case .noAudio(let id) = self { return "No saved audio for meeting \(id). Audio is saved from 27 Nov, when \"Keep meeting audio\" is on." }
            return nil
        }
    }

    static func run(meeting: UUID, extraNames: String) async throws -> URL {
        guard let folder = MeetingAudioFolder.standard(), folder.hasAudio(meeting) else { throw Problem.noAudio(meeting) }
        // The same names a live meeting gets: Settings, then GitHub authors, then any given here.
        let github = GitHubPeople.names(from: (try? BridgeFiles.standard())?.pipeline()?.prs ?? [])
        let names = MeetingVocabulary.parse((UserDefaults.standard.string(forKey: "names") ?? "") + "\n" + extraNames) + github
        let vocabulary = MeetingVocabulary.build(names: names, terms: Vocabulary.phase0)

        var report = "# Transcriber comparison\n\nMeeting `\(meeting.uuidString)`, run \(Date()).\n"
        report += "Both engines were given the same \(vocabulary.count) words, names first: \(names.joined(separator: ", ")).\n"
        for speaker in Speaker.allCases {
            let url = folder.file(meeting, speaker)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let offset = SavedAudio.startSeconds(url)
            var runs: [(TranscriberEngine, [TranscriberEngine.Result], Double)] = []
            for engine in TranscriberEngine.allCases {
                let began = Date()
                let lines = try await SavedAudio.transcribe(url, engine: engine, farField: speaker == .me, vocabulary: vocabulary)
                runs.append((engine, lines, Date().timeIntervalSince(began)))
            }
            report += "\n## \(speaker.label)\n\n| Engine | Lines | Words | Seconds to run |" + names.map { " \($0) |" }.joined() + "\n"
            report += "|---|---|---|---|" + names.map { _ in "---|" }.joined() + "\n"
            for (engine, lines, seconds) in runs {
                let text = lines.map(\.text).joined(separator: " ")
                let words = text.split(whereSeparator: \.isWhitespace).count
                let hits = names.map { " \(occurrences(of: $0, in: text)) |" }.joined()
                report += "| \(engine.label) | \(lines.count) | \(words) | \(String(format: "%.1f", seconds)) |\(hits)\n"
            }
            for (engine, lines, _) in runs {
                report += "\n### \(speaker.label), \(engine.label)\n\n"
                for line in lines {
                    let t = Int(line.start + offset)
                    report += String(format: "[%02d:%02d] ", t / 60, t % 60) + line.text + "\n"
                }
            }
        }
        let out = folder.root.deletingLastPathComponent().appendingPathComponent("Comparisons", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let file = out.appendingPathComponent("\(meeting.uuidString)-\(stamp).md")
        try report.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    private static func occurrences(of name: String, in text: String) -> Int {
        text.lowercased().components(separatedBy: name.lowercased()).count - 1
    }
}
