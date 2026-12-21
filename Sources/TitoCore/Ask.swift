import Foundation

/// A question Tito hands to the bridge, which runs it through the coding agent.
/// Written as JSON into the app's own folder; the bridge picks it up from there.
public struct AskRequest: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// What does this refer to in our systems, and how is it built?
        case explain
        /// Does what was said match the code on dev?
        case check
        /// The user's own question about the selected lines.
        case ask
        /// Notes from the whole transcript (10 Dec): `selected` holds it all, `context` the title.
        case notes

        public var label: String {
            switch self {
            case .explain: "Explain"
            case .check: "Check"
            case .ask: "Ask"
            case .notes: "Notes"
            }
        }
    }

    public let id: String
    public let kind: Kind
    public let question: String?
    /// The lines the question is about, one per line as "Speaker: text".
    public let selected: String
    /// Settled lines around them, for context.
    public let context: String
    /// Seconds since 1970, so the bridge (Python) can read it without conversion.
    public let createdAt: Double
    /// For notes: the names typed in Settings › Meetings, comma-separated, so misheard names are
    /// spelled right. Nil for questions.
    public var names: String? = nil
    /// The meeting it came from (BridgeFiles.submit sets it), so deleting the meeting finds every
    /// request it made, even ones the meeting kept no id for (BridgeLeftovers.requests).
    public var meeting: String? = nil
}

public enum AskBuilder {
    /// How far before the selection the context reaches.
    public static let contextBefore: Double = 120
    /// How far after the selection the context reaches.
    public static let contextAfter: Double = 30
    /// With nothing selected, the subject is this much of the latest audio.
    public static let defaultWindow: Double = 120
    /// What the global shortcuts ask about: "what was just said".
    public static let quickWindow: Double = 30

    public static func make(
        kind: AskRequest.Kind, question: String?, store: TranscriptStore,
        selected: Set<Int>, id: String, now: Date, window: Double = defaultWindow, excluding: Set<Int> = []
    ) -> AskRequest {
        // `excluding`: lines the agent shouldn't get, the call heard again by the mic (Repeats).
        let subjectIDs = (selected.isEmpty ? store.ids(inLast: window) : selected).subtracting(excluding)
        let subject = store.lines.filter { subjectIDs.contains($0.id) }

        var context: [TranscriptLine] = []
        if let first = subject.first, let last = subject.last {
            let from = first.audioStart - contextBefore
            let to = last.audioEnd + contextAfter
            context = store.lines.filter {
                $0.isFinal && !subjectIDs.contains($0.id) && !excluding.contains($0.id) && $0.audioEnd >= from && $0.audioStart <= to
            }
        }

        return AskRequest(
            id: id, kind: kind, question: question,
            selected: render(subject), context: render(context),
            createdAt: now.timeIntervalSince1970
        )
    }

    private static func render(_ lines: [TranscriptLine]) -> String {
        lines.map { "\($0.speaker.label): \($0.text)" }.joined(separator: "\n")
    }
}

/// What the bridge writes back.
public struct AskAnswer: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable {
        /// Still being written: `markdown` is the text so far.
        case partial
        case done
        case failed
    }

    public let id: String
    public let status: Status
    public let markdown: String?
    public let error: String?
    /// What the agent is doing right now, in plain words ("Reading a file"), while partial.
    public let activity: String?
    /// How long the agent took.
    public let seconds: Double?
    /// What this answer was worth at Claude's prices, exact decimal dollars ("0.0412"); nil
    /// from helpers before 27 Nov.
    public var cost: String? = nil
    /// True when Tito stopped the call before Claude reported a cost, so `cost` is an estimate
    /// from the tokens it saw, and can only be too low.
    public var estimated: Bool? = nil
}

/// The bridge's heartbeat file, rewritten every few seconds while it runs.
public struct BridgeStatus: Codable, Sendable, Equatable {
    public let pid: Int
    /// Seconds since 1970 of the last beat.
    public let at: Double
    /// Progress while it builds or refreshes the index, e.g. "3/18"; nil when idle.
    public let indexing: String?
    /// When the index last finished updating, seconds since 1970.
    public let indexUpdatedAt: Double?

    public enum ClaudeState: String, Codable, Sendable {
        case ok, missing, signedOut
    }

    /// Whether Claude Code is installed and signed in, as far as the helper can tell.
    public let claude: ClaudeState?
    public let repoCount: Int?
    public let lastError: String?
    /// The Tito.app the helper runs from; nil from helpers before 7 Dec, or one run from the repo.
    public var app: String? = nil
    /// Whether the helper could read the repos folder; nil before it first tried.
    public var repos: RepoFolder? = nil
    /// The repos the helper found in the folder, by name, and why the last one it skipped wasn't
    /// indexed (21 Dec): found isn't the same as indexed, and setup said "No GitHub repos found".
    public var reposFound: [String]? = nil
    public var indexProblem: String? = nil

    public struct RepoFolder: Codable, Sendable, Equatable {
        /// "ok", "blocked" (macOS refused) or "missing".
        public let state: String
        public let folder: String?

        public init(state: String, folder: String?) {
            self.state = state
            self.folder = folder
        }
    }

    /// The bridge beats every 5 s; four missed beats means it has stopped.
    public func isAlive(now: Date) -> Bool {
        now.timeIntervalSince1970 - at <= 20
    }
}

extension TranscriptStore {
    /// Lines that started within the last `seconds` of audio, measured back from the newest line.
    public func ids(inLast seconds: Double) -> Set<Int> {
        guard let newest = lines.map(\.audioEnd).max() else { return [] }
        return Set(lines.filter { $0.audioStart >= newest - seconds }.map(\.id))
    }
}

/// The files a question leaves in ~/.tito/shared/Bridge, so deleting its meeting can remove
/// them too. Before 8 Dec they stayed: the request (selected lines plus about 150 s of
/// transcript) for 30 days in done/, the answer for a day (security review, 8 Dec).
public enum BridgeLeftovers {
    /// Names in requests/, answers/ and done/ for one question, by the id the app gave it.
    public static func names(for id: String) -> (requests: [String], answers: [String], done: [String]) {
        let file = id + ".json"
        return (requests: [file, file + ".working", "." + file + ".partial"],
                answers: [file, file + ".tmp"],
                done: [file, "stale-" + file, "unreadable-" + file, "unreadable-" + file + ".working"])
    }

    /// Of the files in requests/ or done/, the ones a meeting's requests left, with each request's
    /// id (for its answer). Until 11 Dec, deleting a meeting removed only the questions it had
    /// saved answers for: its notes request (the whole transcript), the questions behind dismissed
    /// or trimmed-away cards and stale-* files stayed in done/ for 30 days (security audit, 11 Dec).
    public static func requests(of meetings: Set<String>, in files: [(name: String, data: Data)]) -> [(name: String, id: String)] {
        struct Tag: Decodable { let id: String; let meeting: String? }
        return files.compactMap { file in
            guard let tag = try? JSONDecoder().decode(Tag.self, from: file.data), let meeting = tag.meeting, meetings.contains(meeting),
                  !tag.id.contains("/"), !tag.id.hasPrefix(".") else { return nil }
            return (file.name, tag.id)
        }
    }
}
