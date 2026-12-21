import Foundation

/// Asking about a saved meeting after it ended (5 Dec): Explain or Check on lines picked in its
/// saved page, by ⌥⌘E / ⌥⌘K or right-click. The question goes to the helper exactly like a live
/// one; the answer is saved into the meeting, after the lines it was about.
///
/// Lines are named by their index in `MeetingRecord.lines`, as the saved page names them.
public enum SavedAsk {
    /// What a shortcut asks about: the selected lines; with none, the `window` seconds of the
    /// meeting before the player's position (if the audio has been played); otherwise nothing.
    /// Hidden lines (the call heard again by the mic, see Repeats) are left out.
    public static func subject(_ r: MeetingRecord, selected: Set<Int>, playhead: Double?, window: Double,
                               hidden: Set<Int> = []) -> [Int] {
        let picked = selected.isEmpty
            ? playhead.map { at in r.lines.indices.filter { r.lines[$0].end >= at - window && r.lines[$0].start <= at } } ?? []
            : Array(selected)
        return picked.filter { r.lines.indices.contains($0) && !hidden.contains($0) }.sorted()
    }

    /// The request for the helper: the subject lines, and the lines around them for context,
    /// reaching as far as a live question's do (AskBuilder).
    public static func request(kind: AskRequest.Kind, record r: MeetingRecord, lines: [Int], hidden: Set<Int> = [],
                               id: String, now: Date) -> AskRequest? {
        let subject = lines.filter { r.lines.indices.contains($0) && !hidden.contains($0) }.sorted()
        guard let first = subject.first, let last = subject.last else { return nil }
        let from = r.lines[first].start - AskBuilder.contextBefore
        let to = r.lines[last].end + AskBuilder.contextAfter
        let picked = Set(subject)
        let context = r.lines.indices.filter {
            !picked.contains($0) && !hidden.contains($0) && r.lines[$0].end >= from && r.lines[$0].start <= to
        }
        return AskRequest(id: id, kind: kind, question: nil, selected: render(r, subject), context: render(r, context),
                          createdAt: now.timeIntervalSince1970)
    }

    /// The answer as the meeting keeps it, before anything has come back: placed at the start of
    /// the last line asked about, so the saved page shows it after that turn.
    public static func record(kind: AskRequest.Kind, record r: MeetingRecord, lines: [Int], id: UUID, now: Date) -> AnswerRecord? {
        let subject = lines.filter { r.lines.indices.contains($0) }.sorted()
        guard let first = subject.first, let last = subject.last else { return nil }
        var answer = AnswerRecord(id: id, kind: kind, subject: render(r, [first]), question: nil,
                                  askedAt: r.lines[last].start, markdown: nil, error: nil, seconds: nil, createdAt: now)
        answer.askedLater = true
        return answer
    }

    private static func render(_ r: MeetingRecord, _ indices: [Int]) -> String {
        indices.map { "\(r.lines[$0].speaker.label): \(r.lines[$0].text)" }.joined(separator: "\n")
    }
}
