import Foundation

/// One settled line of a saved meeting.
public struct MeetingLine: Codable, Sendable, Equatable {
    public let speaker: Speaker
    /// Seconds from the start of the meeting.
    public let start: Double
    public let end: Double
    public let text: String

    public init(speaker: Speaker, start: Double, end: Double, text: String) {
        self.speaker = speaker
        self.start = start
        self.end = end
        self.text = text
    }
}

/// A question asked during a meeting and what came back.
public struct AnswerRecord: Codable, Sendable, Equatable, Identifiable {
    /// What an answer's subject becomes when the line it quotes is deleted: the subject kept the
    /// line word for word in search and transcript.md after the line was gone (security audit,
    /// 11 Dec). The answer's own text is the model's words, and is kept.
    public static let deletedSubject = "A deleted line"

    /// A line as a subject quotes it, the way questions send it (AskBuilder): "Call: words".
    public static func quoting(_ speaker: Speaker, _ text: String) -> String { "\(speaker.label): \(text)" }

    public let id: UUID
    public let kind: AskRequest.Kind
    /// The first line it was about, "Call: …", word for word (AnswerRecord.quoting), or
    /// `deletedSubject` once that line is deleted.
    public var subject: String
    public let question: String?
    /// Seconds from the start of the meeting when it was asked.
    public let askedAt: Double
    public var markdown: String?
    public var error: String?
    public var seconds: Double?
    public let createdAt: Date
    /// What the answer was worth at Claude's prices, exact decimal dollars; nil for answers
    /// saved before 27 Nov evening. `costEstimated`: Tito stopped it before Claude reported one.
    public var cost: String? = nil
    public var costEstimated: Bool? = nil
    /// True for an answer asked after the meeting, from its saved page (5 Dec); `createdAt` is
    /// when, and `askedAt` places it after the lines it was about. Nil for answers asked live.
    public var askedLater: Bool? = nil

    public init(id: UUID, kind: AskRequest.Kind, subject: String, question: String?, askedAt: Double,
                markdown: String?, error: String?, seconds: Double?, createdAt: Date) {
        self.id = id
        self.kind = kind
        self.subject = subject
        self.question = question
        self.askedAt = askedAt
        self.markdown = markdown
        self.error = error
        self.seconds = seconds
        self.createdAt = createdAt
    }
}

/// A saved meeting. Self-contained and free of file paths, with its own ID and
/// created and changed times, so a cloud sync can be added later without migrating.
public struct MeetingRecord: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var title: String
    public let startedAt: Date
    public var duration: Double
    public let createdAt: Date
    public var updatedAt: Date
    public var lines: [MeetingLine]
    public var answers: [AnswerRecord]
    /// Words fixed by hand, re-applied whenever the transcript is rebuilt. Nil for meetings with
    /// none, and for those saved before 1 Dec.
    public var fixes: [TranscriptFix]? = nil
    /// Stretches deleted by hand (speaker and times, never the words), left out again whenever the
    /// transcript is rebuilt. Nil for meetings with none, and for those saved before 10 Dec.
    public var removals: [TranscriptRemoval]? = nil
    /// The meeting's notes (see MeetingNotes.swift); nil until written.
    public var notes: MeetingNotes? = nil

    public init(id: UUID, title: String, startedAt: Date, duration: Double, createdAt: Date, updatedAt: Date,
                lines: [MeetingLine], answers: [AnswerRecord]) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.duration = duration
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lines = lines
        self.answers = answers
    }

    /// Builds the record from a live transcript. Unfinished text is left out.
    public static func make(id: UUID = UUID(), title: String, startedAt: Date, duration: Double,
                            store: TranscriptStore, answers: [AnswerRecord], now: Date) -> MeetingRecord {
        MeetingRecord(
            id: id, title: title, startedAt: startedAt, duration: duration, createdAt: now, updatedAt: now,
            lines: store.lines.filter(\.isFinal).map {
                MeetingLine(speaker: $0.speaker, start: $0.audioStart, end: $0.audioEnd, text: $0.text)
            },
            answers: answers
        )
    }

    /// Consecutive lines by one speaker, joined for reading.
    public var turns: [(speaker: Speaker, start: Double, text: String)] {
        var result: [(speaker: Speaker, start: Double, text: String)] = []
        for line in lines {
            if let last = result.last, last.speaker == line.speaker {
                result[result.count - 1].text += " " + line.text
            } else {
                result.append((line.speaker, line.start, line.text))
            }
        }
        return result
    }
}

/// What the meetings list shows.
public struct MeetingSummary: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let title: String
    public let startedAt: Date
    public let duration: Double
    public let answerCount: Int
}

/// Markdown and plain-text versions of a meeting, for export. PDF is drawn by the app
/// from the plain text.
public enum MeetingExport {
    public static func markdown(_ m: MeetingRecord) -> String {
        var out = ["# \(m.title)", "", "\(dateText(m.startedAt)) · \(SessionReport.durationText(m.duration))", ""]
        if let notes = m.notes?.markdown, !notes.isEmpty {
            out += ["## Notes", "", notes, ""]
        }
        if !m.answers.isEmpty {
            out += ["## Answers", ""]
            for a in m.answers {
                out.append("**\(a.kind.label)** \(when(a, code: true)): \(a.question ?? a.subject)")
                out.append("")
                out.append(a.markdown ?? "_No answer: \(a.error ?? "unknown error")_")
                out.append("")
            }
        }
        out += ["## Transcript", ""]
        for t in m.turns {
            out.append("`\(SessionReport.clock(t.start))` **\(t.speaker.label):** \(t.text)")
            out.append("")
        }
        return out.joined(separator: "\n")
    }

    public static func plainText(_ m: MeetingRecord) -> String {
        var out = [m.title, "\(dateText(m.startedAt)) · \(SessionReport.durationText(m.duration))", ""]
        if let notes = m.notes?.markdown, !notes.isEmpty {
            out += ["NOTES", "", stripMarkdown(notes), ""]
        }
        if !m.answers.isEmpty {
            out += ["ANSWERS", ""]
            for a in m.answers {
                out.append("\(a.kind.label) \(when(a, code: false)): \(a.question ?? a.subject)")
                out.append(stripMarkdown(a.markdown ?? "No answer: \(a.error ?? "unknown error")"))
                out.append("")
            }
        }
        out += ["TRANSCRIPT", ""]
        for t in m.turns {
            out.append("\(SessionReport.clock(t.start)) \(t.speaker.label): \(t.text)")
            out.append("")
        }
        return out.joined(separator: "\n")
    }

    /// "Standup Billing API 2026-11-25.pdf"
    public static func fileName(_ m: MeetingRecord, ext: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_"))
        let cleaned = String(m.title.unicodeScalars.map { allowed.contains($0) ? Character($0) : " " })
        let title = cleaned.split(separator: " ").joined(separator: " ")
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return "\(title.isEmpty ? "Meeting" : title) \(f.string(from: m.startedAt)).\(ext)"
    }

    /// "at 12:07", or for an answer asked after the meeting "about 12:07, asked later (Fri 5 Dec 2026, 15:10)".
    static func when(_ a: AnswerRecord, code: Bool) -> String {
        let clock = code ? "`\(SessionReport.clock(a.askedAt))`" : SessionReport.clock(a.askedAt)
        return a.askedLater == true ? "about \(clock), asked later (\(dateText(a.createdAt)))" : "at \(clock)"
    }

    static func dateText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE d MMM yyyy, HH:mm"
        return f.string(from: date)
    }

    static func stripMarkdown(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            var l = String(line)
            while l.hasPrefix("#") { l.removeFirst() }
            return l.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
                .trimmingCharacters(in: .whitespaces)
        }.joined(separator: "\n")
    }
}
