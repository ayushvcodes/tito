import Foundation

/// A word or phrase someone fixed by hand in a transcript ("Preya" to "Priya").
///
/// Kept with the meeting, so the fix survives what rebuilds the transcript: the live meeting's
/// save every minute (it starts again from the live text) and "Transcribe again" (new text from
/// the audio). Each rebuild re-applies the meeting's fixes with `TranscriptFix.apply`.
public struct TranscriptFix: Codable, Sendable, Equatable {
    public let from: String
    public let to: String
    public let speaker: Speaker
    /// When the fixed line started, seconds into the meeting.
    public let start: Double
    /// True when every match in the meeting was fixed, not just the one clicked.
    public let everywhere: Bool

    public init(from: String, to: String, speaker: Speaker, start: Double, everywhere: Bool) {
        self.from = from
        self.to = to
        self.speaker = speaker
        self.start = start
        self.everywhere = everywhere
    }

    /// How far, in seconds, a re-applied fix looks from its line's start for the same words.
    public static let nearby: Double = 10

    /// Re-applies fixes to lines. A fix for one line applies to that speaker's lines starting
    /// within `nearby` seconds of it; an `everywhere` fix to every line. Returns the fixes that
    /// found nothing to change and aren't already in the text.
    @discardableResult
    public static func apply(_ fixes: [TranscriptFix], to lines: inout [MeetingLine]) -> [TranscriptFix] {
        var missed: [TranscriptFix] = []
        for fix in fixes {
            var changed = 0, present = false
            for i in lines.indices where fix.everywhere || (lines[i].speaker == fix.speaker && abs(lines[i].start - fix.start) <= nearby) {
                let (text, count) = WordFix.replace(fix.from, with: fix.to, in: lines[i].text)
                if count > 0 { lines[i] = lines[i].withText(text) }
                changed += count
                if WordFix.count(fix.to, in: lines[i].text) > 0 { present = true }
            }
            if changed == 0 && !present { missed.append(fix) }
        }
        return missed
    }
}

/// Whole-word find and replace for transcript fixes, ignoring case.
public enum WordFix {
    /// Replaces every whole-word match of `from` in `text` with `to`. A match that already reads
    /// `to` is left alone, so applying a fix twice changes nothing ("pull" to "pull request"
    /// doesn't become "pull request request").
    public static func replace(_ from: String, with to: String, in text: String) -> (text: String, count: Int) {
        let source = text as NSString
        var out = "", last = 0, count = 0
        for range in matches(from, in: text) {
            let rest = source.substring(from: range.location)
            if rest.range(of: to, options: [.anchored, .caseInsensitive]) != nil, to.count > from.count { continue }
            out += source.substring(with: NSRange(location: last, length: range.location - last)) + to
            last = range.location + range.length
            count += 1
        }
        out += source.substring(from: last)
        return (out, count)
    }

    /// How many whole-word matches of `word` there are in `text`, ignoring case.
    public static func count(_ word: String, in text: String) -> Int {
        matches(word, in: text).count
    }

    /// Replaces the characters at `range` (UTF-16, as NSString counts them) with `to`.
    public static func replace(range: NSRange, with to: String, in text: String) -> String {
        (text as NSString).replacingCharacters(in: range, with: to)
    }

    /// The word around `index` (UTF-16): letters, digits, apostrophes and hyphens inside a word.
    public static func word(at index: Int, in text: String) -> NSRange? {
        let s = text as NSString
        guard index >= 0, index < s.length, isWordChar(s.character(at: index)) else { return nil }
        var start = index, end = index + 1
        while start > 0, isWordChar(s.character(at: start - 1)) { start -= 1 }
        while end < s.length, isWordChar(s.character(at: end)) { end += 1 }
        return NSRange(location: start, length: end - start)
    }

    /// What changed between a line and its edited version, widened to whole words:
    /// ("We met Preya today", "We met Priya today") gives ("Preya", "Priya"). Nil when nothing changed.
    public static func change(from old: String, to new: String) -> (from: String, to: String)? {
        guard old != new else { return nil }
        let a = Array(old), b = Array(new)
        var prefix = 0
        while prefix < min(a.count, b.count), a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < min(a.count, b.count) - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        // Widen to word edges, so a fix is always a whole word or phrase.
        while prefix > 0, a[prefix - 1].isLetter || a[prefix - 1].isNumber || a[prefix - 1] == "'" || a[prefix - 1] == "-" { prefix -= 1 }
        while suffix > 0, a[a.count - suffix].isLetter || a[a.count - suffix].isNumber || a[a.count - suffix] == "'" || a[a.count - suffix] == "-" { suffix -= 1 }
        let from = String(a[prefix..<(a.count - suffix)]).trimmingCharacters(in: .whitespaces)
        let to = String(b[prefix..<(b.count - suffix)]).trimmingCharacters(in: .whitespaces)
        return from.isEmpty && to.isEmpty ? nil : (from, to)
    }

    /// Fixes kept for future meetings ("Also fix in future meetings"), applied to new text.
    public static func applyAll(_ fixes: [FutureFix], to text: String) -> String {
        fixes.reduce(text) { replace($1.from, with: $1.to, in: $0).text }
    }

    static func matches(_ word: String, in text: String) -> [NSRange] {
        let needle = word.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return [] }
        let pattern = "(?<![\\p{L}\\p{N}'-])" + NSRegularExpression.escapedPattern(for: needle) + "(?![\\p{L}\\p{N}'-])"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
    }

    private static func isWordChar(_ c: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(c) else { return false }
        return CharacterSet.alphanumerics.contains(scalar) || c == 39 || c == 45 || c == 0x2019  // ' - ’
    }
}

/// A fix Tito applies to every new transcript, from "Also fix in future meetings".
public struct FutureFix: Codable, Sendable, Equatable, Hashable {
    public let from: String
    public let to: String

    public init(from: String, to: String) {
        self.from = from
        self.to = to
    }
}

extension MeetingLine {
    public func withText(_ text: String) -> MeetingLine {
        MeetingLine(speaker: speaker, start: start, end: end, text: text)
    }
}

extension MeetingRecord {
    /// Fixes the words at `range` in line `index`: that one place, or every whole-word match in
    /// the meeting when `everywhere`. Records the fix so rebuilds keep it. Returns nil when the
    /// line or range doesn't exist.
    public mutating func fix(line index: Int, range: NSRange, to: String, everywhere: Bool) -> TranscriptFix? {
        guard lines.indices.contains(index), NSMaxRange(range) <= (lines[index].text as NSString).length else { return nil }
        let line = lines[index]
        let from = (line.text as NSString).substring(with: range)
        let to = to.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !from.isEmpty, from != to else { return nil }
        let fix = TranscriptFix(from: from, to: to, speaker: line.speaker, start: line.start, everywhere: everywhere)
        if everywhere {
            for i in lines.indices {
                let (text, count) = WordFix.replace(from, with: to, in: lines[i].text)
                if count > 0 { lines[i] = lines[i].withText(text) }
            }
        } else {
            lines[index] = line.withText(WordFix.replace(range: range, with: to, in: line.text))
        }
        fixes = (fixes ?? []) + [fix]
        return fix
    }

    /// How many whole-word matches of `word` the meeting has.
    public func count(_ word: String) -> Int {
        lines.reduce(0) { $0 + WordFix.count(word, in: $1.text) }
    }
}
