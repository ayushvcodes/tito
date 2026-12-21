import Foundation

/// A meeting's notes (10 Dec): summary, decisions, action items, open questions, and the repos
/// and pull requests that came up, written by the agent from the whole transcript. Written when a
/// meeting ends (Settings › Meetings › Write notes when a meeting ends) and whenever asked.
public struct MeetingNotes: Codable, Sendable, Equatable {
    public var markdown: String?
    public var error: String?
    public let createdAt: Date
    /// The transcript they were written from (`NotesBuilder.fingerprint`), to tell when it has
    /// changed since: a fix, a deleted line, Transcribe again, more said in a live meeting.
    public let basis: String
    /// Written by themselves when the meeting ended, rather than asked for.
    public var automatic: Bool
    public var seconds: Double?
    /// What they were worth at the provider's prices, exact decimal dollars, as for answers.
    public var cost: String?
    public var costEstimated: Bool?
    /// Taken away because lines they were written from were deleted (11 Dec): notes may repeat
    /// what a deleted line said, and a deleted line has to go from search and the meeting folder.
    public var removed: Bool?

    /// Whether these notes were written after the line at `start` (seconds into the meeting) was said.
    public func cover(lineAt start: Double, meetingStart: Date) -> Bool {
        markdown != nil && meetingStart.addingTimeInterval(start) <= createdAt
    }

    /// The same notes, with their text taken away (see `removed`). Undo keeps the original.
    public func removedForDeletedLines() -> MeetingNotes {
        var out = MeetingNotes(markdown: nil, error: nil, createdAt: createdAt, basis: basis, automatic: automatic)
        out.removed = true
        return out
    }

    public init(markdown: String?, error: String?, createdAt: Date, basis: String, automatic: Bool) {
        self.markdown = markdown
        self.error = error
        self.createdAt = createdAt
        self.basis = basis
        self.automatic = automatic
    }
}

public enum NotesBuilder {
    /// Fewer words than this and a meeting gets no notes by itself (a test, a false start).
    public static let minimumWords = 50

    /// The lines notes are written from: every line, without the call heard again by the mic.
    public static func lines(_ r: MeetingRecord, hidden: Set<Int>) -> [MeetingLine] {
        r.lines.indices.filter { !hidden.contains($0) }.map { r.lines[$0] }
    }

    /// A short, stable summary of the transcript's words, speakers and times (FNV-1a, 64 bits).
    /// Swift's own hash changes every launch, so it can't be stored.
    public static func fingerprint(_ lines: [MeetingLine]) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for line in lines {
            for byte in "\(line.speaker.label)|\(Int(line.start * 10))|\(line.text)\n".utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x100000001b3
            }
        }
        return String(hash, radix: 16)
    }

    public static func wordCount(_ lines: [MeetingLine]) -> Int {
        lines.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
    }

    /// Whether a meeting that just ended gets notes by itself: turned on, enough said, and an agent
    /// that writes them with no tools (Claude Code). With any other, only Write notes sends a meeting.
    public static func writesAutomatically(_ r: MeetingRecord, hidden: Set<Int>, enabled: Bool,
                                           provider: Provider = .claudeSubscription) -> Bool {
        enabled && provider.writesNotesWithoutTools && wordCount(lines(r, hidden: hidden)) >= minimumWords
    }

    /// Whether the transcript has changed since the notes were written.
    public static func isStale(_ notes: MeetingNotes, record r: MeetingRecord, hidden: Set<Int>) -> Bool {
        notes.markdown != nil && notes.basis != fingerprint(lines(r, hidden: hidden))
    }

    /// The request for the helper: the whole transcript as turns, each with its time, and the
    /// names Tito knows, so the notes spell people right.
    public static func request(_ r: MeetingRecord, hidden: Set<Int>, id: String, now: Date, names: [String] = []) -> AskRequest? {
        let kept = lines(r, hidden: hidden)
        guard !kept.isEmpty else { return nil }
        var turns: [(speaker: Speaker, start: Double, text: String)] = []
        for line in kept {
            if let last = turns.last, last.speaker == line.speaker {
                turns[turns.count - 1].text += " " + line.text
            } else {
                turns.append((line.speaker, line.start, line.text))
            }
        }
        let transcript = turns.map { "[\(TimeText.clock($0.start))] \($0.speaker.label): \($0.text)" }.joined(separator: "\n")
        var request = AskRequest(id: id, kind: .notes, question: nil, selected: transcript,
                                 context: "\(r.title), \(TimeText.clock(r.duration)) long", createdAt: now.timeIntervalSince1970)
        if !names.isEmpty { request.names = names.joined(separator: ", ") }
        return request
    }

    /// As text for a file or a copy: the notes with a line saying when they were written.
    public static func document(_ notes: MeetingNotes, title: String) -> String? {
        guard let markdown = notes.markdown, !markdown.isEmpty else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d MMM yyyy, h:mm a"
        return "# Notes: \(title)\n\nWritten by Tito from the transcript, \(f.string(from: notes.createdAt)).\n\n\(markdown)\n"
    }
}
