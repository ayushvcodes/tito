import Foundation

/// Names as people say them, and the speech engine's text turned back into names.
///
/// The engine hears "AcmeCloud" as "acme cloud" (or worse), so the vocabulary is given
/// to it in spoken form too, and final text is corrected back to the written name.
public enum SpokenVocabulary {
    /// "AcmeCloud" -> "Acme Cloud"; "billing-api" -> "billing api"; "origin/dev" ->
    /// "origin dev". Nil when the spoken form is the same as the name.
    public static func spoken(_ term: String) -> String? {
        var out = ""
        var previous: Character?
        for c in term {
            if c == "-" || c == "/" || c == "_" || c == "." {
                out.append(" ")
            } else {
                if let p = previous, c.isUppercase, p.isLowercase || p.isNumber { out.append(" ") }
                out.append(c)
            }
            previous = c
        }
        let spoken = out.split(separator: " ").joined(separator: " ")
        return spoken == term ? nil : spoken
    }

    /// The vocabulary to give the engine: every name, plus its spoken form.
    public static func expanded(_ terms: [String]) -> [String] {
        var seen: Set<String> = []
        return terms.flatMap { [$0] + (spoken($0).map { [$0] } ?? []) }.filter { seen.insert($0.lowercased()).inserted }
    }

    /// Replaces spoken forms of two or more words ("store front z", "acme web app") with the
    /// written name. Single words are left alone: too likely to be ordinary speech.
    public static func correct(_ text: String, terms: [String]) -> String {
        var result = text
        for term in terms {
            guard let spoken = spoken(term) else { continue }
            let words = spoken.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }
            guard words.count >= 2 else { continue }
            let pattern = "\\b" + words.joined(separator: "[\\s-]+") + "\\b"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: NSRegularExpression.escapedTemplate(for: term))
        }
        return result
    }
}

/// Spoken fillers ("um", "uh") taken out of settled text. Words people mean are kept.
public enum FillerWords {
    private static let fillers: Set<String> = ["um", "umm", "uh", "uhh", "uhm", "erm", "er", "hmm", "mm"]

    public static func strip(_ text: String) -> String {
        var words: [String] = []
        var capitalizeNext = false
        for raw in text.split(separator: " ", omittingEmptySubsequences: true) {
            let core = raw.lowercased().trimmingCharacters(in: .punctuationCharacters)
            if fillers.contains(core) {
                // "Um, so" -> "So": carry a sentence end, and capitalise what follows a dropped opener.
                if let last = raw.last, ".?!".contains(last), !words.isEmpty, let prev = words.popLast() {
                    words.append(prev.trimmingCharacters(in: CharacterSet(charactersIn: ",")) + String(last))
                }
                if words.isEmpty || (words.last?.last.map { ".?!".contains($0) } ?? false) { capitalizeNext = true }
                continue
            }
            var word = String(raw)
            if capitalizeNext, let first = word.first {
                word = first.uppercased() + word.dropFirst()
                capitalizeNext = false
            }
            words.append(word)
        }
        return words.joined(separator: " ")
    }
}
