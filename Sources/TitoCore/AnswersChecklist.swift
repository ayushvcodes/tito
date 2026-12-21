import Foundation

/// What the helper's installer found, from ~/.tito/shared/Bridge/install-check.json (7 Dec).
public struct InstallCheck: Codable, Sendable, Equatable {
    /// Seconds since 1970 when the installer ran.
    public let at: Double
    /// Apple's command-line tools: Python and git work.
    public let tools: Bool
    /// The Tito.app the installer ran from.
    public let app: String?

    public init(at: Double, tools: Bool, app: String?) {
        self.at = at
        self.tools = tools
        self.app = app
    }
}

/// Setup's Answers step, and the top of Settings › Answers, as four lines (7 Dec): Apple's tools,
/// Tito's helper, the agent, and the repos folder. Each is checked live and has at most one fix,
/// so a step that can't work says why instead of "Starting Tito's helper…" forever.
public struct AnswersChecklist: Sendable, Equatable {
    public enum State: Sendable, Equatable { case ok, todo, working, problem }

    public enum Fix: Sendable, Equatable {
        case turnOn
        case showInstaller
        case openLoginItems
        case allowRepoAccess
        case openFilesAndFolders
        case chooseFolder
        case installClaude
        case signInClaude
        /// Opens Node.js's Mac installer in the browser (nodeInstaller).
        case downloadNode
        /// Puts pnpm's install command (pnpmInstall) on the clipboard.
        case copyPnpmCommand
        /// pnpm's own page of install methods, for anyone who'd rather choose.
        case pnpmOtherWays
        /// Asks the helper to look at the agent again, after installing what it needed: it only
        /// looks by itself when a key is saved.
        case checkAgent
    }

    /// The Mac installer for Node.js's current long-term-support version, which installs to
    /// /usr/local/bin, where the helper looks (agents.node_bin_dir). nodejs.org keeps every
    /// version's installer, so the link keeps working; move it when Tito moves to a newer Node.
    /// Its download page leads with a version manager's script instead (clean-account test, 21 Dec).
    public static let nodeInstaller = "https://nodejs.org/dist/v26.15.1/node-v26.15.1.pkg"
    /// pnpm's own installer: needs no Node, installs to ~/Library/pnpm, where the helper looks
    /// (adapters.pnpm_path), so Check finds it without a new Terminal window.
    public static let pnpmInstall = "curl -fsSL https://get.pnpm.io/install.sh | sh -"
    public static let pnpmPage = "https://pnpm.io/installation"

    public struct Line: Sendable, Equatable {
        public let title: String
        public let state: State
        public let detail: String
        public let fixes: [Fix]
    }

    public let tools: Line
    public let helper: Line
    /// The agent in one line, for a summary. Setup shows `agentChecks` instead.
    public let agent: Line
    public let repos: Line
    /// What the chosen agent needs, one check each (21 Dec): for Claude Code on your plan, that
    /// it's installed and signed in; for an API key, the key, Node.js, pnpm, the connector Tito
    /// installs with them, and whether it answered a test. Before, only the first missing thing
    /// showed, as text inside one line (clean-account test, 21 Dec).
    public let agentChecks: [Line]

    public var lines: [Line] { [tools, helper, agent, repos] }
    public var allOK: Bool { lines.allSatisfy { $0.state == .ok } }

    /// How long a just-installed helper gets to send its first heartbeat.
    public static let startGrace: Double = 30

    public struct Agent: Sendable, Equatable {
        public let label: String
        public let isSubscription: Bool
        /// From the helper's agents.json; nil until it has looked at this agent.
        public let keySet: Bool?
        public let installProblem: String?
        /// "node" or "pnpm": which button the problem gets (ProviderStatus.installNeeds).
        public let installNeeds: String?
        public let requirements: ProviderStatus.Requirements?
        public let checking: Bool
        public let ready: Bool?
        public let problem: String?
        /// The model picked for an agent that has no default, or nil when it needs none.
        public let model: Model?
        public enum Model: Sendable, Equatable { case none, picked(String) }

        public init(label: String, isSubscription: Bool, keySet: Bool?, installProblem: String?, installNeeds: String? = nil,
                    requirements: ProviderStatus.Requirements? = nil, checking: Bool = false, ready: Bool? = nil, problem: String? = nil,
                    model: Model? = nil) {
            self.model = model
            self.label = label
            self.isSubscription = isSubscription
            self.keySet = keySet
            self.installProblem = installProblem
            self.installNeeds = installNeeds
            self.requirements = requirements
            self.checking = checking
            self.ready = ready
            self.problem = problem
        }

        /// "OpenRouter" from "OpenRouter (API key)".
        var name: String { label.components(separatedBy: " (").first ?? label }
    }

    /// `startedAt`: when the helper was last installed or turned on (the installer's run, or Turn
    /// on in the app), for the 30-second "hasn't started"; nil when neither happened.
    public static func make(registration: HelperRegistration, status: BridgeStatus?, install: InstallCheck?,
                            startedAt: Date?, agent: Agent, appPath: String, lastError: String?,
                            workspace: String, home: String = NSHomeDirectory(), now: Date) -> AnswersChecklist {
        let alive = status?.isAlive(now: now) == true
        let checks = agentChecks(agent, status: status, alive: alive)
        return AnswersChecklist(
            tools: toolsLine(install: install, alive: alive),
            helper: helperLine(registration: registration, status: status, startedAt: startedAt, alive: alive,
                               appPath: appPath, lastError: lastError, now: now),
            agent: agent.requirements == nil ? agentLine(agent, status: status, alive: alive) : summary(checks, agent: agent),
            repos: reposLine(status: status, alive: alive, workspace: workspace, home: home),
            agentChecks: checks)
    }

    static func toolsLine(install: InstallCheck?, alive: Bool) -> Line {
        let title = "Apple's command-line tools"
        if install?.tools == false {
            return Line(title: title, state: .problem,
                        detail: "Not installed. Apple's installer is open in a separate window. Click Install there. When it is done, click Show the installer. Then double-click Install Tito helper again.",
                        fixes: [.showInstaller])
        }
        if install?.tools == true || alive {
            return Line(title: title, state: .ok, detail: "Installed.", fixes: [])
        }
        return Line(title: title, state: .todo,
                    detail: "Free tools from Apple for Python and git. The helper installer checks for them. If they are missing, it opens Apple's installer.",
                    fixes: [])
    }

    static func helperLine(registration: HelperRegistration, status: BridgeStatus?, startedAt: Date?,
                           alive: Bool, appPath: String, lastError: String?, now: Date) -> Line {
        let title = "Tito's helper"
        if alive {
            if let other = status?.app, other != appPath {
                return Line(title: title, state: .problem,
                            detail: "It runs from a different copy of Tito (\(other)). Install the helper from this copy. Click Show the installer. Then double-click Install Tito helper.",
                            fixes: [.showInstaller])
            }
            return Line(title: title, state: .ok,
                        detail: "Running.", fixes: [])
        }
        if registration == .needsApproval {
            return Line(title: title, state: .problem,
                        detail: "macOS needs your permission. Open System Settings › General › Login Items & Extensions. Then turn on Tito.",
                        fixes: [.openLoginItems])
        }
        // Installed or turned on, but no heartbeat yet: wait 30 s, then say so.
        if let startedAt {
            if now.timeIntervalSince(startedAt) < startGrace {
                return Line(title: title, state: .working, detail: "Starting…", fixes: [])
            }
            let why = lastError.map { " Last message: \($0)" } ?? ""
            return Line(title: title, state: .problem,
                        detail: "The helper did not start.\(why) Click Show the installer. Then double-click Install Tito helper again. The installer finds what is missing.",
                        fixes: [.showInstaller])
        }
        if case .unavailable = registration {
            return Line(title: title, state: .todo,
                        detail: "Tito cannot install its helper by itself. Click Show the installer. In Finder, double-click Install Tito helper. Terminal opens and shows Done when the install is complete. Then close Terminal.",
                        fixes: [.showInstaller])
        }
        return Line(title: title, state: .todo,
                    detail: "A small program that reads your code and sends your questions to your AI. It runs in the background while Tito is open.",
                    fixes: [.turnOn])
    }

    static func agentLine(_ agent: Agent, status: BridgeStatus?, alive: Bool) -> Line {
        let title = "Answer with"
        if agent.isSubscription {
            switch status?.claude {
            case .missing?:
                return Line(title: title, state: .problem,
                            detail: "\(agent.label): Claude Code is not installed on this Mac. Install it and sign in one time. Then Tito finds it.",
                            fixes: [.installClaude])
            case .signedOut?:
                return Line(title: title, state: .problem,
                            detail: "\(agent.label): Claude Code is signed out. Open Terminal, type claude, and sign in.",
                            fixes: [.signInClaude])
            default:
                return Line(title: title, state: alive ? .ok : .todo,
                            detail: "\(agent.label): uses your Claude Code and your Claude plan.", fixes: [])
            }
        }
        if let problem = agent.installProblem {
            switch agent.installNeeds {
            case "node"?:
                return Line(title: title, state: .problem, detail: "\(agent.label): \(problem)", fixes: [.downloadNode, .checkAgent])
            case "pnpm"?:
                return Line(title: title, state: .problem, detail: "\(agent.label): \(problem)\n\(pnpmInstall)",
                            fixes: [.copyPnpmCommand, .checkAgent, .pnpmOtherWays])
            default:
                return Line(title: title, state: .problem, detail: "\(agent.label): \(problem)", fixes: [])
            }
        }
        if agent.keySet == true {
            return Line(title: title, state: .ok, detail: "\(agent.label): your key is in your Keychain.", fixes: [])
        }
        return Line(title: title, state: .todo, detail: "\(agent.label): paste your key, then click Save.", fixes: [])
    }

    static func agentChecks(_ agent: Agent, status: BridgeStatus?, alive: Bool) -> [Line] {
        let waiting = "Tito checks this when the helper runs."
        if agent.isSubscription {
            let missing = status?.claude == .missing
            let installed = missing
                ? Line(title: "Claude Code", state: .problem, detail: "Not installed on this Mac. Install Claude Code and sign in one time. Then Tito finds it.", fixes: [.installClaude])
                : Line(title: "Claude Code", state: alive ? .ok : .todo, detail: alive ? "Installed." : waiting, fixes: [])
            let signedIn: Line
            if status?.claude == .signedOut {
                signedIn = Line(title: "Signed in", state: .problem, detail: "Claude Code is signed out. Open Terminal, type claude, and sign in.", fixes: [.signInClaude])
            } else if alive && !missing {
                signedIn = Line(title: "Signed in", state: .ok, detail: "Signed in with your Claude plan.", fixes: [])
            } else {
                signedIn = Line(title: "Signed in", state: .todo, detail: missing ? "Install Claude Code first." : waiting, fixes: [])
            }
            return [installed, signedIn]
        }
        let keySaved = agent.keySet == true
        let key = keySaved
            ? Line(title: "API key", state: .ok, detail: "Saved in your Keychain.", fixes: [])
            : Line(title: "API key", state: .todo, detail: "Paste your key, then click Save. Tito keeps the key in your Keychain.", fixes: [])
        guard let needs = agent.requirements else {
            // A program you install yourself, or a helper from before 21 Dec: one line from its message.
            if agent.installProblem != nil {
                let line = agentLine(agent, status: status, alive: alive)
                return [key, Line(title: "\(agent.name) installed", state: line.state, detail: line.detail, fixes: line.fixes)]
            }
            return [key]
        }
        let node = needs.node
            ? Line(title: "Node.js", state: .ok, detail: "Installed.", fixes: [])
            : Line(title: "Node.js", state: .todo, detail: "Not installed. Click Download Node.js and open the installer. When the install is done, click Check.",
                   fixes: [.downloadNode, .checkAgent])
        let pnpm = needs.pnpm
            ? Line(title: "pnpm", state: .ok, detail: "Installed.", fixes: [])
            : Line(title: "pnpm", state: .todo, detail: "Not installed. Click Copy command. Paste the command in Terminal and press Return. When it is done, click Check.\n\(pnpmInstall)",
                   fixes: [.copyPnpmCommand, .checkAgent, .pnpmOtherWays])
        var model: Line?
        switch agent.model {
        case .picked(let name)?: model = Line(title: "Model", state: .ok, detail: "\(name).", fixes: [])
        case .none?: model = Line(title: "Model", state: .todo,
                                  detail: "\(agent.name) has no default model. Select a model from the list. If the list is empty, click Check.",
                                  fixes: [.checkAgent])
        case nil: model = nil
        }
        let ready = keySaved && needs.node && needs.pnpm
        let connector: Line
        switch needs.connector {
        case "installed": connector = Line(title: "\(agent.name)'s connector", state: .ok, detail: "Installed.", fixes: [])
        case "installing": connector = Line(title: "\(agent.name)'s connector", state: .working, detail: "Installing. The first install takes about one minute.", fixes: [])
        default:
            connector = Line(title: "\(agent.name)'s connector", state: .todo,
                             detail: ready ? "Tito installs it when you click Check." : "Tito installs it after the items above are done.",
                             fixes: ready ? [.checkAgent] : [])
        }
        let works: Line
        if agent.checking {
            works = Line(title: "Answers", state: .working, detail: "Checking…", fixes: [])
        } else if !ready || model?.state == .todo {
            works = Line(title: "Answers", state: .todo, detail: "Tito tests your AI after the items above are done.", fixes: [])
        } else if agent.ready == true {
            works = Line(title: "Answers", state: .ok, detail: "\(agent.name) answered a test question.", fixes: [])
        } else if let problem = agent.problem {
            works = Line(title: "Answers", state: .problem, detail: problem, fixes: [.checkAgent])
        } else if needs.connector == "installed" {
            works = Line(title: "Answers", state: .ok, detail: "Ready. Click Check to test it again.", fixes: [])
        } else {
            works = Line(title: "Answers", state: .todo, detail: "Click Check to install the connector and test your AI.", fixes: [.checkAgent])
        }
        return [key, node, pnpm, connector] + (model.map { [$0] } ?? []) + [works]
    }

    /// The agent's checks as one line: done when all are, else the first one that isn't.
    static func summary(_ checks: [Line], agent: Agent) -> Line {
        guard let first = checks.first(where: { $0.state != .ok }) else {
            return Line(title: "Answer with", state: .ok, detail: "\(agent.label): ready.", fixes: [])
        }
        return Line(title: "Answer with", state: first.state, detail: "\(agent.label): \(first.title): \(first.detail)", fixes: first.fixes)
    }

    static func reposLine(status: BridgeStatus?, alive: Bool, workspace: String, home: String) -> Line {
        let title = "Your repos"
        let folder = Self.short(status?.repos?.folder ?? workspace, home: home)
        guard alive, let repos = status?.repos else {
            return Line(title: title, state: .todo,
                        detail: "Tito checks this when the helper runs. The helper reads \(folder).", fixes: [])
        }
        switch repos.state {
        case "ok":
            let count = status?.repoCount ?? 0
            // Found isn't indexed (21 Dec): say what was found, and why it isn't read yet.
            if count == 0, let found = status?.reposFound, !found.isEmpty {
                let names = RepoScan.list(found)
                if status?.indexing != nil {
                    return Line(title: title, state: .working, detail: "Found \(names) in \(folder). Reading \(found.count == 1 ? "it" : "them") now…", fixes: [])
                }
                if let why = status?.indexProblem {
                    return Line(title: title, state: .problem,
                                detail: "Found \(names) in \(folder). Tito cannot read \(found.count == 1 ? "it" : "them") yet. Reason: \(why)", fixes: [])
                }
                return Line(title: title, state: .working, detail: "Found \(names) in \(folder). Tito reads \(found.count == 1 ? "it" : "them") soon.", fixes: [])
            }
            if count == 0, status?.indexing == nil {
                return Line(title: title, state: .problem,
                            detail: "No GitHub repos in \(folder) or in the folders one level down. Select the folder that holds your repos.",
                            fixes: [.chooseFolder])
            }
            return Line(title: title, state: .ok,
                        detail: count > 0 ? "\(count) \(count == 1 ? "repo" : "repos") from \(folder)." : "Reading \(folder)…",
                        fixes: [])
        // The helper reads a new folder only after you allow it in its own dialog (8 Dec).
        case "waiting":
            return Line(title: title, state: .working,
                        detail: "The helper asks if it can read \(folder). Click Allow in its window.", fixes: [])
        case "refused":
            return Line(title: title, state: .problem,
                        detail: "You did not allow the helper to read \(folder). Select the folder again to see the question again.",
                        fixes: [.chooseFolder])
        case "notAllowed":
            return Line(title: title, state: .problem,
                        detail: "Tito cannot use \(folder). Select a folder inside your home folder. Do not select the home folder itself, ~/Library, or a hidden folder.",
                        fixes: [.chooseFolder])
        case "blocked":
            return Line(title: title, state: .problem,
                        detail: "macOS does not let the helper read \(folder). Click Allow access. Then click Allow when macOS asks about Tito. If you clicked Don't Allow before, turn on Tito in System Settings › Privacy & Security › Files & Folders.",
                        fixes: [.allowRepoAccess, .openFilesAndFolders])
        default:
            return Line(title: title, state: .problem,
                        detail: "\(folder) does not exist. Select the folder that holds your repos.", fixes: [.chooseFolder])
        }
    }

    /// "~/Documents/code" for a path in the home folder. `home` is the real one: inside the app's
    /// sandbox NSHomeDirectory() is the app's container.
    static func short(_ path: String, home: String) -> String {
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

extension AnswersChecklist.Fix {
    public var label: String {
        switch self {
        case .turnOn: "Turn on"
        case .showInstaller: "Show the installer"
        case .openLoginItems: "Open System Settings"
        case .allowRepoAccess: "Allow access"
        case .openFilesAndFolders: "Open Privacy settings"
        case .chooseFolder: "Choose another folder…"
        case .installClaude: "Get Claude Code"
        case .signInClaude: "How to sign in"
        case .downloadNode: "Download Node.js"
        case .copyPnpmCommand: "Copy command"
        case .pnpmOtherWays: "Other ways to install"
        case .checkAgent: "Check"
        }
    }
}
