import Foundation

/// The agents Tito can answer with (the helper's bridge/agents.py has how each one runs).
/// Rule (2 Dec): a subscription only through the provider's own, unmodified program, so the one
/// subscription choice is Claude Code run directly; the rest use your own API key, through ACP.
public enum Provider: String, CaseIterable, Sendable, Identifiable {
    case claudeSubscription = "claude-subscription"
    case claude, codex, openrouter, gemini, antigravity

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .claudeSubscription: "Claude (your subscription)"
        case .claude: "Claude (Anthropic API key)"
        case .codex: "OpenAI Codex (API key)"
        case .openrouter: "OpenRouter (API key)"
        case .gemini: "Gemini CLI (API key)"
        case .antigravity: "Antigravity (API key)"
        }
    }

    /// Runs Claude Code directly with your Claude plan (no API key).
    public var isSubscription: Bool { self == .claudeSubscription }

    /// Writes notes with no tools at all (10 Dec), so a meeting can't make it read or send anything.
    /// Only Claude Code, which Tito starts itself; API-key agents keep their own tools and an open
    /// network, so automatic notes don't run with them (decided 10 Dec): you choose each time.
    public var writesNotesWithoutTools: Bool { self == .claudeSubscription }

    /// The models offered on the direct Claude Code path; ACP agents list their own.
    public static let claudeCodeModels: [(id: String, name: String)] = [
        ("haiku", "Haiku (fastest)"), ("sonnet", "Sonnet"), ("opus", "Opus (most careful)"),
    ]
}

/// What the helper knows about each provider (Bridge/agents.json): never a key, only whether
/// one is saved.
public struct ProviderStatus: Codable, Sendable, Equatable {
    public struct Model: Codable, Sendable, Equatable, Hashable {
        public let id: String
        public let name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    public let label: String?
    public let note: String?
    public let keyName: String?
    public let keyURL: String?
    public let keySet: Bool?
    public let readOnly: String?
    public let installProblem: String?
    /// What the agent still needs before it can start: "node" or "pnpm" (21 Dec), for the button
    /// that gets it. Nil when nothing is missing.
    public let installNeeds: String?
    /// For an agent Tito installs with pnpm, each thing it needs, checked separately (21 Dec).
    public let requirements: Requirements?
    /// A check of the agent is running now.
    public let checking: Bool?
    /// The agent has no default model, so one must be picked (OpenRouter), and the prefix its
    /// models start with.
    public let requireModel: Bool?
    public let modelPrefix: String?
    public let ready: Bool?
    public let problem: String?
    public let models: [Model]?
    public let checkedAt: Double?
}

extension ProviderStatus {
    public struct Requirements: Codable, Sendable, Equatable {
        public let node: Bool
        public let pnpm: Bool
        /// "installed", "installing" or "missing": the agent's connector, installed with pnpm.
        public let connector: String

        public init(node: Bool, pnpm: Bool, connector: String) {
            self.node = node
            self.pnpm = pnpm
            self.connector = connector
        }
    }
}

public enum ProviderStatuses {
    public static func decode(_ data: Data) -> [String: ProviderStatus] {
        (try? JSONDecoder().decode([String: ProviderStatus].self, from: data)) ?? [:]
    }
}
