import Foundation

/// Room lines that are the call heard again through the microphone.
///
/// On the Mac's speakers, with echo cancellation off (it turned the microphone down too much for
/// calls), the microphone hears the call, so each Call line comes back as a Room line in slightly
/// different words (30 Nov: 621 of 806 Room lines; 3 Dec 8:18: nearly all). A Room line is a
/// repeat when 70% of its words are among the words of the Call lines said within 8 s of it; a
/// one-word line only when the call says the same word within 1.5 s. Repeats are hidden, never
/// deleted; a setting shows them again.
public enum Repeats {
    public static let window: Double = 8
    public static let share: Double = 0.7
    public static let sameMoment: Double = 1.5

    /// Indices of the Room items that repeat Call items. `items` in any order.
    public static func indices(_ items: [(speaker: Speaker, start: Double, text: String)]) -> Set<Int> {
        let calls = items.enumerated().filter { $0.element.speaker == .others }
            .map { (start: $0.element.start, words: words($0.element.text)) }
            .sorted { $0.start < $1.start }
        guard !calls.isEmpty else { return [] }
        var out = Set<Int>()
        for (i, item) in items.enumerated() where item.speaker == .me {
            let mine = words(item.text)
            // One word ("Okay.") is a repeat only when the call says exactly it within 1.5 s;
            // otherwise it's your own short reply, and stays.
            if mine.count == 1 {
                if calls.contains(where: { abs($0.start - item.start) <= sameMoment && $0.words == mine }) { out.insert(i) }
                continue
            }
            guard mine.count >= 2 else { continue }
            var heard: [String: Int] = [:]
            for call in calls where abs(call.start - item.start) <= window {
                for w in call.words { heard[w, default: 0] += 1 }
            }
            guard !heard.isEmpty else { continue }
            var matched = 0
            for w in mine where (heard[w] ?? 0) > 0 {
                heard[w]! -= 1
                matched += 1
            }
            if Double(matched) / Double(mine.count) >= share { out.insert(i) }
        }
        return out
    }

    static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
    }
}

extension MeetingRecord {
    /// The lines' indices that repeat the call (see Repeats).
    public var repeatedLineIndices: Set<Int> {
        Repeats.indices(lines.map { ($0.speaker, $0.start, $0.text) })
    }

    /// The meeting without the repeated lines, for copying, export and answers.
    public var withoutRepeats: MeetingRecord {
        let hidden = repeatedLineIndices
        guard !hidden.isEmpty else { return self }
        var copy = self
        copy.lines = lines.enumerated().filter { !hidden.contains($0.offset) }.map(\.element)
        return copy
    }
}

extension TranscriptStore {
    /// Ids of settled Room lines that repeat the call.
    public var repeatedIDs: Set<Int> {
        let settled = lines.filter(\.isFinal)
        return Set(Repeats.indices(settled.map { ($0.speaker, $0.audioStart, $0.text) }).map { settled[$0].id })
    }
}
