import Foundation


/// Where the words came from. The two audio streams are told apart, not people:
/// `.me` is this Mac's microphone, shown as "Room" (you, and anyone in the room with you);
/// `.others` is audio this Mac plays, shown as "Call" (people on Zoom, Meet and so on).
public enum Speaker: String, Sendable, Codable, CaseIterable {
    case me
    case others

    public var label: String {
        switch self {
        case .me: "Room"
        case .others: "Call"
        }
    }
}

/// One result from the speech-to-text engine.
///
/// All times are seconds since the session started, on one clock, so that
/// `receivedAt - audioEnd` is how long the words took to reach us.
public struct TranscriptUpdate: Sendable, Equatable {
    public let speaker: Speaker
    public let text: String
    /// `false` while the engine may still change its mind ("volatile"), `true` once settled.
    public let isFinal: Bool
    public let audioStart: Double
    public let audioEnd: Double
    public let receivedAt: Double

    public init(
        speaker: Speaker, text: String, isFinal: Bool,
        audioStart: Double, audioEnd: Double, receivedAt: Double
    ) {
        self.speaker = speaker
        self.text = text
        self.isFinal = isFinal
        self.audioStart = audioStart
        self.audioEnd = audioEnd
        self.receivedAt = receivedAt
    }
}

/// A line as shown in the panel and written to the report.
/// One deletion during a live meeting: the lines with their places, and what to record so the
/// saved meeting leaves them out (see TranscriptRemovals.swift).
public struct LiveDeletion: Sendable, Equatable {
    public let lines: [RemovedLine]
    public let removals: [TranscriptRemoval]
    public var count: Int { lines.count }

    public init(lines: [RemovedLine], removals: [TranscriptRemoval]) {
        self.lines = lines
        self.removals = removals
    }
}

/// A live line deleted by hand, with the place it had, for Undo.
public struct RemovedLine: Sendable, Equatable {
    public let index: Int
    public let line: TranscriptLine
}

public struct TranscriptLine: Sendable, Equatable, Identifiable {
    public let id: Int
    public let speaker: Speaker
    public var text: String
    public var isFinal: Bool
    public let audioStart: Double
    public var audioEnd: Double
}

/// Turns the engine's stream of volatile and final results into readable lines.
///
/// Rules, per speaker:
/// - At most one unfinished (volatile) line. A newer volatile result replaces its text.
/// - A final result takes the volatile line's place, keeping its id. Settled lines are
///   never merged, moved or removed, so nothing the reader has seen disappears.
///   (Merging them caused exactly that; see the regression test.) Grouping into
///   paragraphs is done when reading, by `startsTurn(at:)` and `turns`.
public struct TranscriptStore: Sendable {
    /// Consecutive settled lines by one speaker, joined for reading.
    public struct Turn: Sendable, Equatable {
        public let speaker: Speaker
        public let start: Double
        public let text: String
    }

    public private(set) var lines: [TranscriptLine] = []
    private var nextID = 0

    public init() {}

    /// True when the line at `index` should carry a speaker label: the first line,
    /// or the first after someone else spoke.
    public func startsTurn(at index: Int) -> Bool {
        index == 0 || lines[index - 1].speaker != lines[index].speaker
    }

    /// Settled lines grouped into paragraphs by speaker. Unfinished text is left out.
    public var turns: [Turn] {
        var result: [Turn] = []
        for line in lines where line.isFinal {
            if let last = result.last, last.speaker == line.speaker {
                result[result.count - 1] = Turn(speaker: last.speaker, start: last.start, text: last.text + " " + line.text)
            } else {
                result.append(Turn(speaker: line.speaker, start: line.audioStart, text: line.text))
            }
        }
        return result
    }

    public mutating func apply(_ update: TranscriptUpdate) {
        var text = update.text.trimmingCharacters(in: .whitespacesAndNewlines)
        // The engine sometimes turns silence or noise into a lone "." or ","; treat it as nothing.
        if text.unicodeScalars.allSatisfy({ !CharacterSet.alphanumerics.contains($0) }) { text = "" }
        let volatileIndex = lines.lastIndex { $0.speaker == update.speaker && !$0.isFinal }

        guard update.isFinal else {
            if let i = volatileIndex, text.isEmpty {
                lines.remove(at: i)   // unsettled text only; settled lines are never removed
            } else if let i = volatileIndex {
                lines[i].text = text
                lines[i].audioEnd = update.audioEnd
            } else if !text.isEmpty {
                append(update, text: text, isFinal: false)
            }
            return
        }

        if text.isEmpty {
            // The engine sometimes settles a stretch to nothing. A real sentence the reader already
            // saw (three or more words) is kept as said; a lone "uh" or noise goes (26 Nov review).
            if let i = volatileIndex {
                if Self.wordCount(lines[i].text) >= 3 {
                    lines[i].isFinal = true
                    lines[i].audioEnd = update.audioEnd
                } else {
                    lines.remove(at: i)
                }
            }
            return
        }

        if let i = volatileIndex {
            lines[i].text = text
            lines[i].isFinal = true
            lines[i].audioEnd = update.audioEnd
        } else {
            append(update, text: text, isFinal: true)
        }
    }

    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).filter { $0.contains(where: \.isLetter) }.count
    }

    private mutating func append(_ update: TranscriptUpdate, text: String, isFinal: Bool) {
        lines.append(TranscriptLine(
            id: nextID, speaker: update.speaker, text: text, isFinal: isFinal,
            audioStart: update.audioStart, audioEnd: update.audioEnd
        ))
        nextID += 1
    }
}

extension TranscriptStore {
    // Fixes made by hand during the meeting (see TranscriptFixes.swift). Here, because only
    // this file can change `lines`.
    /// Replaces a settled line's text (a fix made during the meeting). Unsettled text can't be
    /// fixed: the engine may still change it.
    public mutating func setText(_ text: String, ofLine id: Int) {
        guard let i = lines.firstIndex(where: { $0.id == id }), lines[i].isFinal else { return }
        lines[i].text = text
    }

    /// Deletes settled lines by hand (10 Dec), returning each with its place for Undo. Unsettled
    /// text can't be deleted: the engine is still writing it.
    public mutating func removeLines(ids: Set<Int>) -> [RemovedLine] {
        let removed = lines.indices.filter { ids.contains(lines[$0].id) && lines[$0].isFinal }
            .map { RemovedLine(index: $0, line: lines[$0]) }
        let gone = Set(removed.map(\.line.id))
        lines.removeAll { gone.contains($0.id) }
        return removed
    }

    /// Undo: puts deleted lines back where they were.
    public mutating func restore(_ removed: [RemovedLine]) {
        for item in removed.sorted(by: { $0.index < $1.index }) where !lines.contains(where: { $0.id == item.line.id }) {
            lines.insert(item.line, at: min(item.index, lines.count))
        }
    }

    /// Every whole-word match in settled lines.
    public mutating func replaceEverywhere(_ from: String, with to: String) {
        for i in lines.indices where lines[i].isFinal {
            lines[i].text = WordFix.replace(from, with: to, in: lines[i].text).text
        }
    }
}
