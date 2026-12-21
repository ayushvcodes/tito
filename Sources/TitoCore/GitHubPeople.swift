import Foundation

/// People's names from GitHub, for the speech engine: the authors of the pull requests in the
/// pipeline, most active first.
///
/// Why: the speech engine misspells colleagues' names ("Preya" for Priya), and the people who
/// write the code are the people named in the meeting. GitHub gives a display name for some
/// ("Priya Shah") and none for others, so the name comes from the login then: "ArjunMehtaAcme"
/// is Arjun, and "priya-acmedev" and "rohanacmedev" are Priya and Rohan, because "acmedev" is a
/// suffix other logins share. A login that can't be split ("jdoe42") gives nothing rather than a
/// made-up word; add that person in Settings instead.
public enum GitHubPeople {
    public struct Author: Equatable, Sendable {
        public let login: String
        public let name: String?
        public init(login: String, name: String?) { self.login = login; self.name = name }
    }

    /// Spoken names, most active author first: each person's first name, then their full
    /// display name when it has more than one word.
    public static func names(from prs: [PipelinePR]) -> [String] {
        var counts: [String: Int] = [:]
        var displayNames: [String: String] = [:]
        for pr in prs where pr.bot != true && !pr.author.isEmpty {
            counts[pr.author, default: 0] += 1
            if let name = pr.authorName, !name.isEmpty { displayNames[pr.author] = name }
        }
        let authors = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { Author(login: $0.key, name: displayNames[$0.key]) }
        return names(for: authors)
    }

    public static func names(for authors: [Author]) -> [String] {
        let suffixes = sharedSuffixes(authors.map(\.login))
        var out: [String] = []
        var seen: Set<String> = []
        func add(_ word: String) {
            if seen.insert(word.lowercased()).inserted { out.append(word) }
        }
        for author in authors {
            let display = (author.name ?? "").split(separator: " ").map(String.init)
            // A display name that is just the login ("Tejzinc") says nothing more than the login.
            let justLogin = display.count == 1 && display[0].lowercased() == author.login.lowercased()
            if !display.isEmpty, !justLogin {
                if let first = display.first, first.count >= 2 { add(capitalized(first)) }
                if display.count > 1 { add(display.map(capitalized).joined(separator: " ")) }
            } else if let first = firstName(login: author.login, suffixes: suffixes) {
                add(first)
            }
        }
        return out
    }

    /// "ArjunMehtaAcme" -> ["arjun", "mehta", "acme"]; "priya-acmedev" -> ["priya", "acmedev"].
    static func tokens(_ login: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var previous: Character?
        for c in login {
            if c == "-" || c == "_" || c == "." || c.isNumber {
                if !current.isEmpty { parts.append(current) }
                current = ""
            } else {
                if let p = previous, c.isUppercase, p.isLowercase, !current.isEmpty {
                    parts.append(current)
                    current = ""
                }
                current.append(c)
            }
            previous = c
        }
        if !current.isEmpty { parts.append(current) }
        return parts.map { $0.lowercased() }
    }

    /// Words that end two or more logins (a company or team tag: "acmedev", "acme").
    static func sharedSuffixes(_ logins: [String]) -> Set<String> {
        var counts: [String: Int] = [:]
        for login in logins {
            let t = tokens(login)
            if t.count > 1, let last = t.last { counts[last, default: 0] += 1 }
        }
        return Set(counts.filter { $0.value >= 2 }.map(\.key))
    }

    static func firstName(login: String, suffixes: Set<String>) -> String? {
        let t = tokens(login)
        if t.count > 1 { return t[0].count >= 3 ? capitalized(t[0]) : nil }
        guard let only = t.first else { return nil }
        for suffix in suffixes where only.hasSuffix(suffix) && only.count - suffix.count >= 3 {
            return capitalized(String(only.dropLast(suffix.count)))
        }
        return nil
    }

    private static func capitalized(_ word: String) -> String {
        word.prefix(1).uppercased() + word.dropFirst().lowercased()
    }
}
