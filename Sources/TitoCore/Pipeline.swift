import Foundation

/// One pull request in the pipeline file the helper writes (Pipeline/pipeline.json).
public struct PipelinePR: Codable, Sendable, Equatable, Identifiable {
    public enum State: String, Codable, Sendable { case open, merged, closed }
    /// Where an open PR stands.
    public enum Stage: String, Codable, Sendable { case draft, ready, changes, approved }

    public let repo: String
    public let number: Int
    public let title: String
    public let state: State
    public let stage: Stage?
    public let author: String
    /// The author's GitHub display name ("Priya Shah"), when they set one. Nil in files written
    /// before 27 Nov.
    public let authorName: String?
    /// A bot's PR (dependency bumps). Hidden by default; it isn't anyone's work in flight.
    public let bot: Bool?
    public let base: String
    public let head: String?
    public let createdAt: String?
    public let updatedAt: String?
    public let mergedAt: String?
    public let closedAt: String?
    public let url: String

    public var id: String { "\(repo)#\(number)" }

    /// "updated 1 day ago", "merged 2 days ago", "closed 3 hours ago".
    public func age(now: Date) -> String {
        let (verb, stamp): (String, String?) = switch state {
        case .open: ("updated", updatedAt ?? createdAt)
        case .merged: ("merged", mergedAt)
        case .closed: ("closed", closedAt)
        }
        guard let stamp, let date = RepoIndexEntry.parseDate(stamp) else { return verb }
        let hours = Int(now.timeIntervalSince(date) / 3600)
        if hours < 1 { return "\(verb) just now" }
        if hours < 24 { return "\(verb) \(hours) \(hours == 1 ? "hour" : "hours") ago" }
        let days = hours / 24
        return "\(verb) \(days) \(days == 1 ? "day" : "days") ago"
    }
}

public struct PipelineSnapshot: Codable, Sendable, Equatable {
    public let generatedAt: String?
    public let windowDays: Int
    public let prs: [PipelinePR]

    public init(generatedAt: String?, windowDays: Int, prs: [PipelinePR]) {
        self.generatedAt = generatedAt
        self.windowDays = windowDays
        self.prs = prs
    }

    public struct Board: Sendable, Equatable {
        public var draft: [PipelinePR] = []
        public var ready: [PipelinePR] = []
        public var changes: [PipelinePR] = []
        public var approved: [PipelinePR] = []
        public var merged: [PipelinePR] = []
        public var closed: [PipelinePR] = []

        public var openCount: Int { draft.count + ready.count + changes.count + approved.count }
    }

    /// Open work by stage (most recently updated first), then merged and closed (newest first).
    public func board(repo: String?, includeBots: Bool) -> Board {
        var b = Board()
        let chosen = prs.filter { (repo == nil || $0.repo == repo) && (includeBots || $0.bot != true) }
        for pr in chosen.sorted(by: { ($0.updatedAt ?? "") > ($1.updatedAt ?? "") }) where pr.state == .open {
            switch pr.stage ?? .ready {
            case .draft: b.draft.append(pr)
            case .ready: b.ready.append(pr)
            case .changes: b.changes.append(pr)
            case .approved: b.approved.append(pr)
            }
        }
        b.merged = chosen.filter { $0.state == .merged }.sorted { ($0.mergedAt ?? "") > ($1.mergedAt ?? "") }
        b.closed = chosen.filter { $0.state == .closed }.sorted { ($0.closedAt ?? "") > ($1.closedAt ?? "") }
        return b
    }

    /// PRs a line of speech mentions: "#1204", "PR 1204", "pull request 1204". A bare number
    /// isn't enough. The same number can exist in several repos; all of them are returned.
    /// Compiled once: this runs for every transcript line on every redraw.
    private static let prNumber = try? NSRegularExpression(
        pattern: #"(?:#|\bPR\s*#?|\bpull request\s*#?)(\d{1,6})\b"#, options: [.caseInsensitive])

    public func mentioned(in text: String) -> [PipelinePR] {
        guard let regex = Self.prNumber else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        let numbers = regex.matches(in: text, range: range).compactMap { match -> Int? in
            Range(match.range(at: 1), in: text).flatMap { Int(text[$0]) }
        }
        var seen: Set<String> = []
        return numbers.flatMap { n in prs.filter { $0.number == n } }.filter { seen.insert($0.id).inserted }
    }
}

extension PipelineSnapshot.Board {
    /// Only the PRs whose title, repo, author or number contain the query (any case).
    /// "#1204" and "1204" both find PR 1204.
    public func filtered(_ query: String) -> PipelineSnapshot.Board {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return self }
        let number = q.hasPrefix("#") ? String(q.dropFirst()) : q
        func keep(_ pr: PipelinePR) -> Bool {
            String(pr.number) == number || pr.title.lowercased().contains(q) || pr.repo.lowercased().contains(q)
                || pr.author.lowercased().contains(q)
        }
        var b = self
        b.draft = draft.filter(keep); b.ready = ready.filter(keep); b.changes = changes.filter(keep)
        b.approved = approved.filter(keep); b.merged = merged.filter(keep); b.closed = closed.filter(keep)
        return b
    }
}
