import Foundation

/// One repo in the index the bridge maintains (`Index/index.json`).
public struct RepoIndexEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String { name }

    /// GitHub repo name, e.g. "billing-api".
    public let name: String
    /// "acme/billing-api".
    public let slug: String
    /// How people say it in meetings: "Ledger", "AcmeCloud", "the MCP".
    public let aliases: [String]
    /// One sentence on what it is.
    public let oneLine: String
    /// When the notes were written, ISO 8601 UTC.
    public let updatedAt: String?
    /// The commit the notes describe: its branch, hash, time (ISO 8601) and title.
    public let branch: String?
    public let sha: String?
    public let commitDate: String?
    public let commitSubject: String?

    public init(name: String, slug: String, aliases: [String], oneLine: String, updatedAt: String?,
                branch: String? = nil, sha: String? = nil, commitDate: String? = nil, commitSubject: String? = nil) {
        self.name = name
        self.slug = slug
        self.aliases = aliases
        self.oneLine = oneLine
        self.updatedAt = updatedAt
        self.branch = branch
        self.sha = sha
        self.commitDate = commitDate
        self.commitSubject = commitSubject
    }

    /// "dev @ 9acfaef · 25 Nov 2026, 2:42 PM", in the given time zone.
    public func commitLine(timeZone: TimeZone) -> String {
        guard let sha else { return "Commit not recorded yet" }
        var line = "\(branch ?? "dev") @ \(sha.prefix(7))"
        if let date = commitDate.flatMap(Self.parseDate) {
            line += " · " + Self.display(date, timeZone: timeZone)
        }
        return line
    }

    /// When the notes were written, in local time, or nil if unknown.
    public func indexedLine(timeZone: TimeZone) -> String? {
        updatedAt.flatMap(Self.parseDate).map { Self.display($0, timeZone: timeZone) }
    }

    static func parseDate(_ text: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: text)
    }

    static func display(_ date: Date, timeZone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "d MMM yyyy, h:mm a"
        return f.string(from: date)
    }

    /// Repo names and aliases, for the speech engine to expect.
    public static func vocabulary(_ entries: [RepoIndexEntry]) -> [String] {
        var seen: Set<String> = []
        var words: [String] = []
        for word in entries.flatMap({ [$0.name] + $0.aliases }) where seen.insert(word.lowercased()).inserted {
            words.append(word)
        }
        return words
    }
}

/// Finds which repos a line of speech mentions, by name or alias.
///
/// Speech-to-text splits and joins words unpredictably ("acme cloud", "billing-a p i"),
/// so both sides are compared with spaces and punctuation removed, over runs of one to
/// four whole words. Whole words only: "ledger" doesn't fire inside "ledgers".
public struct PointerMatcher: Sendable {
    private struct Pattern: Sendable {
        let compact: String
        let entry: RepoIndexEntry
    }

    private let patterns: [Pattern]
    private static let maxWords = 4

    public init(entries: [RepoIndexEntry]) {
        let candidates = entries.flatMap { entry in
            ([entry.name] + entry.aliases.filter { !Self.isGeneric($0) }).compactMap { phrase -> Pattern? in
                let compact = Self.words(phrase).joined()
                return compact.count >= 3 ? Pattern(compact: compact, entry: entry) : nil
            }
        }
        // A phrase two repos both claim can't say which one is meant.
        var owners: [String: Set<String>] = [:]
        for pattern in candidates { owners[pattern.compact, default: []].insert(pattern.entry.name) }
        patterns = candidates.filter { owners[$0.compact]?.count == 1 }
    }

    /// Nicknames too common to point at a repo: "the app", "the platform", or a single
    /// everyday word like "should" or "mockups". A single word still counts when it has a
    /// capital, digit, hyphen or underscore ("Ledger", "ACC", "billing-api").
    static func isGeneric(_ alias: String) -> Bool {
        let trimmed = alias.trimmingCharacters(in: .whitespaces)
        if trimmed.lowercased().hasPrefix("the ") { return true }
        guard words(trimmed).count == 1 else { return false }
        let distinctive = trimmed.unicodeScalars.contains {
            CharacterSet.uppercaseLetters.contains($0) || CharacterSet.decimalDigits.contains($0) || $0 == "-" || $0 == "_"
        }
        return !distinctive
    }

    public func matches(in text: String) -> [RepoIndexEntry] {
        let tokens = Self.words(text)
        var found: [(position: Int, entry: RepoIndexEntry)] = []
        for start in tokens.indices {
            var run = ""
            for end in start..<min(start + Self.maxWords, tokens.count) {
                run += tokens[end]
                for pattern in patterns where pattern.compact == run {
                    found.append((start, pattern.entry))
                }
            }
        }
        var seen: Set<String> = []
        return found.sorted { $0.position < $1.position }
            .map(\.entry)
            .filter { seen.insert($0.name).inserted }
    }

    static func words(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }
}
