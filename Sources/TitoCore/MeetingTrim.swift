import Foundation

/// Trimming a saved meeting to a stretch of it (5 Dec): the transcript, answers and word fixes
/// outside go, and everything left moves so the meeting starts at 0:00 again. The audio is cut by
/// the app with `streamCut`, each stream at its own offset, so both stay in step.
///
/// Times here are seconds on the meeting's clock, the clock every line, answer and fix uses.
public enum MeetingTrim {
    /// How long a silence before the first words, or after the last, makes Tito offer a trim.
    public static let silence: Double = 120
    /// Kept on each side of the conversation, so the first and last words aren't clipped.
    public static let margin: Double = 5

    /// The meeting with only `from`...`to` kept, or nil when that range is empty or keeps nothing.
    /// Lines that overlap the range are kept, clipped to it; answers asked inside it are kept.
    public static func trimmed(_ r: MeetingRecord, from: Double, to: Double) -> MeetingRecord? {
        let a = max(0, from), b = min(r.duration, to)
        guard b > a else { return nil }
        let lines = r.lines.filter { $0.end > a && $0.start < b }.map {
            MeetingLine(speaker: $0.speaker, start: max(0, $0.start - a), end: min(b, $0.end) - a, text: $0.text)
        }
        let answers = r.answers.filter { $0.askedAt >= a && $0.askedAt <= b }.map { old in
            var new = AnswerRecord(id: old.id, kind: old.kind, subject: old.subject, question: old.question,
                                   askedAt: old.askedAt - a, markdown: old.markdown, error: old.error,
                                   seconds: old.seconds, createdAt: old.createdAt)
            new.cost = old.cost
            new.costEstimated = old.costEstimated
            new.askedLater = old.askedLater
            return new
        }
        var out = MeetingRecord(id: r.id, title: r.title, startedAt: r.startedAt.addingTimeInterval(a), duration: b - a,
                                createdAt: r.createdAt, updatedAt: r.updatedAt, lines: lines, answers: answers)
        out.fixes = r.fixes.map { fixes in
            fixes.filter { $0.start >= a && $0.start < b }.map {
                TranscriptFix(from: $0.from, to: $0.to, speaker: $0.speaker, start: $0.start - a, everywhere: $0.everywhere)
            }
        }
        out.notes = r.notes   // kept, and shown as written before the trim (the transcript changed)
        out.removals = r.removals.map { removals in
            removals.filter { $0.end > a && $0.start < b }.map {
                TranscriptRemoval(speaker: $0.speaker, start: max(0, $0.start - a), end: min(b, $0.end) - a)
            }
        }
        return out
    }

    /// Undo trim (11 Dec): the meeting as it was before the trim, minus what was deleted since.
    /// Lines deleted after the trim are recorded on the trimmed clock, so they're moved back onto
    /// the original's before they're applied. Before, Undo trim brought those lines back, and the
    /// kept original held them in the meeting folder (security audit, 11 Dec). Also how that kept
    /// original is cleaned when lines are deleted.
    public static func restored(_ original: MeetingRecord, current: MeetingRecord) -> MeetingRecord {
        let shift = current.startedAt.timeIntervalSince(original.startedAt)
        var out = original
        var removals = out.removals ?? []
        for r in current.removals ?? [] {
            let moved = TranscriptRemoval(speaker: r.speaker, start: r.start + shift, end: r.end + shift)
            if !removals.contains(moved) { removals.append(moved) }
        }
        if !removals.isEmpty {
            TranscriptRemoval.apply(removals, to: &out.lines)
            out.removals = removals
        }
        for answer in current.answers where answer.subject == AnswerRecord.deletedSubject {
            if let i = out.answers.firstIndex(where: { $0.id == answer.id }) { out.answers[i].subject = answer.subject }
        }
        if current.notes?.removed == true { out.notes = current.notes }
        return out
    }

    /// Where to cut one audio stream that starts at `offset` on the meeting clock and lasts
    /// `length` seconds, to keep `from`...`to`: the part of the file to keep (on the file's own
    /// clock) and where the kept part starts on the new meeting clock. Nil when none of the stream
    /// is inside the range.
    public static func streamCut(offset: Double, length: Double, from: Double, to: Double)
        -> (fileStart: Double, fileEnd: Double, newOffset: Double)? {
        let start = max(from, offset), end = min(to, offset + length)
        guard end > start else { return nil }
        return (start - offset, end - offset, start - from)
    }

    /// The conversation with a little margin, when the meeting has `silence` or more with nobody
    /// speaking before it starts or after it ends; nil otherwise. Answers count as part of the
    /// conversation, so one asked after the last words is never trimmed away.
    public static func suggestion(_ r: MeetingRecord) -> (from: Double, to: Double)? {
        let starts = r.lines.map(\.start) + r.answers.map(\.askedAt)
        let ends = r.lines.map(\.end) + r.answers.map(\.askedAt)
        guard let first = starts.min(), let last = ends.max() else { return nil }
        let before = first, after = r.duration - last
        guard before >= silence || after >= silence else { return nil }
        return (before >= silence ? max(0, first - margin) : 0, after >= silence ? min(r.duration, last + margin) : r.duration)
    }
}
