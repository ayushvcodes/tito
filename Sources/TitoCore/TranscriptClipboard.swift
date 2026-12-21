import Foundation

/// One speaker's stretch of a transcript, as copied: who, when (seconds into the meeting), what.
public struct CopiedTurn: Sendable, Equatable {
    public let speaker: Speaker
    public let start: Double
    public let text: String

    public init(speaker: Speaker, start: Double, text: String) {
        self.speaker = speaker
        self.start = start
        self.text = text
    }
}

/// A transcript, or part of one, for the clipboard: only what was said, one paragraph per
/// turn, with no times and no Room or Call (asked for on 30 Nov). Plain text for everything, and
/// HTML so Slack and mail keep the paragraphs.
public enum TranscriptClipboard {
    public static func plain(_ turns: [CopiedTurn]) -> String {
        paragraphs(turns.map(\.text))
    }

    public static func html(_ turns: [CopiedTurn]) -> String {
        html(paragraphs: turns.map(\.text))
    }

    /// Paragraphs separated by a blank line, empty ones dropped.
    public static func paragraphs(_ texts: [String]) -> String {
        texts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    public static func html(paragraphs texts: [String]) -> String {
        texts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            .map { "<p>\(AnswerClipboard.escape($0))</p>" }.joined()
    }
}

public extension TranscriptStore {
    /// Every line said so far, grouped by speaker; unfinished text included, since it's on screen.
    var copiedTurns: [CopiedTurn] { copiedTurns(of: nil) }

    /// The lines with these ids, in order, with lines in a row from one speaker joined.
    /// nil means every line.
    func copiedTurns(of ids: Set<Int>?) -> [CopiedTurn] {
        var out: [CopiedTurn] = []
        var previous: Int?
        for (index, line) in lines.enumerated() where ids?.contains(line.id) ?? true {
            // Joined only when the lines are next to each other: a gap starts a new turn.
            if let last = out.last, last.speaker == line.speaker, previous == index - 1 {
                out[out.count - 1] = CopiedTurn(speaker: last.speaker, start: last.start, text: last.text + " " + line.text)
            } else {
                out.append(CopiedTurn(speaker: line.speaker, start: line.audioStart, text: line.text))
            }
            previous = index
        }
        return out
    }
}

public extension MeetingRecord {
    /// The saved transcript, one entry per turn.
    var copiedTurns: [CopiedTurn] { turns.map { CopiedTurn(speaker: $0.speaker, start: $0.start, text: $0.text) } }
}
