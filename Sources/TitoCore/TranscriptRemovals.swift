import Foundation

/// A stretch of transcript deleted by hand (10 Dec): whose words and when, never the words.
///
/// Kept with the meeting, as word fixes are, because the transcript is rebuilt: from the live
/// text every minute while a meeting is recorded, and from the audio by "Transcribe again". Each
/// rebuild applies the meeting's removals again with `TranscriptRemoval.apply`, so deleted lines
/// stay deleted. The audio isn't changed.
public struct TranscriptRemoval: Codable, Sendable, Equatable, Hashable {
    public let speaker: Speaker
    /// Seconds from the start of the meeting.
    public let start: Double
    public let end: Double

    public init(speaker: Speaker, start: Double, end: Double) {
        self.speaker = speaker
        self.start = start
        self.end = end
    }

    /// A line is covered when it's the same speaker's and its middle falls inside the stretch.
    /// A rebuild from the live text gives the same times; one from the audio may split the words
    /// differently, and the middle of each new line decides.
    public func covers(_ line: MeetingLine) -> Bool {
        let middle = (line.start + line.end) / 2
        return line.speaker == speaker && middle >= start && middle <= end
    }

    /// Drops every line a removal covers.
    public static func apply(_ removals: [TranscriptRemoval], to lines: inout [MeetingLine]) {
        guard !removals.isEmpty else { return }
        lines.removeAll { line in removals.contains { $0.covers(line) } }
    }
}

/// What one deletion took out, to put back on Undo: each line with the place it had.
public struct DeletedLines: Sendable, Equatable {
    public let lines: [MeetingLine]
    public let indices: [Int]
    public let removals: [TranscriptRemoval]
    /// Subjects that quoted a deleted line, by answer, as they were.
    public var subjects: [UUID: String] = [:]
    /// Notes taken away because they were written from a deleted line, as they were.
    public var notes: MeetingNotes? = nil
    public var count: Int { lines.count }
}

extension MeetingRecord {
    /// Deletes the lines at `indices` and records their removals, so rebuilds leave them out.
    /// Nil when none of the indices is a line.
    public mutating func deleteLines(_ indices: Set<Int>) -> DeletedLines? {
        let picked = indices.filter { lines.indices.contains($0) }.sorted()
        guard !picked.isEmpty else { return nil }
        let taken = picked.map { lines[$0] }
        let added = taken.map { TranscriptRemoval(speaker: $0.speaker, start: $0.start, end: $0.end) }
        let drop = Set(picked)
        lines = lines.indices.filter { !drop.contains($0) }.map { lines[$0] }
        var kept = removals ?? []
        for removal in added where !kept.contains(removal) { kept.append(removal) }
        removals = kept
        var deleted = DeletedLines(lines: taken, indices: picked, removals: added)
        // The words go from everything else that quotes them too (security audit, 11 Dec).
        let quoted = Set(taken.map { AnswerRecord.quoting($0.speaker, $0.text) })
        for i in answers.indices where quoted.contains(answers[i].subject) {
            deleted.subjects[answers[i].id] = answers[i].subject
            answers[i].subject = AnswerRecord.deletedSubject
        }
        if let written = notes, taken.contains(where: { written.cover(lineAt: $0.start, meetingStart: startedAt) }) {
            deleted.notes = written
            notes = written.removedForDeletedLines()
        }
        return deleted
    }

    /// Undo: forgets the deletion's removals and puts its lines back where they were.
    public mutating func undoDelete(_ deleted: DeletedLines) {
        let left = (removals ?? []).filter { !deleted.removals.contains($0) }
        removals = left.isEmpty ? nil : left
        for (index, line) in zip(deleted.indices, deleted.lines) where !lines.contains(line) {
            lines.insert(line, at: min(index, lines.count))
        }
        for i in answers.indices where answers[i].subject == AnswerRecord.deletedSubject {
            if let subject = deleted.subjects[answers[i].id] { answers[i].subject = subject }
        }
        if let written = deleted.notes, notes?.removed == true { notes = written }
    }

    /// The transcript's turns as line indices: consecutive visible lines by one speaker, the way
    /// a saved meeting shows them. Hidden lines (repeats of the call) are left out.
    public func turnGroups(hidden: Set<Int> = []) -> [[Int]] {
        var groups: [[Int]] = []
        for (i, line) in lines.enumerated() where !hidden.contains(i) {
            if let last = groups.last?.last, lines[last].speaker == line.speaker {
                groups[groups.count - 1].append(i)
            } else {
                groups.append([i])
            }
        }
        return groups
    }
}
