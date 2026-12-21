import Foundation
@testable import TitoCore

private let suite = "AnswersChecklist"
private let now = Date(timeIntervalSince1970: 10_000)
private let app = "/Applications/Tito.app"

private func status(app: String? = app, repos: BridgeStatus.RepoFolder? = .init(state: "ok", folder: "/Users/x/Developer"),
                    count: Int = 6, claude: BridgeStatus.ClaudeState? = .ok, alive: Bool = true) -> BridgeStatus {
    var s = BridgeStatus(pid: 1, at: alive ? 9_998 : 9_000, indexing: nil, indexUpdatedAt: nil, claude: claude,
                         repoCount: count, lastError: nil)
    s.app = app
    s.repos = repos
    return s
}

private let keyAgent = AnswersChecklist.Agent(label: "Claude (Anthropic API key)", isSubscription: false, keySet: true, installProblem: nil)

private func make(registration: HelperRegistration = .unavailable("x"), status: BridgeStatus? = nil,
                  install: InstallCheck? = nil, startedAt: Date? = nil, agent: AnswersChecklist.Agent = keyAgent,
                  lastError: String? = nil) -> AnswersChecklist {
    AnswersChecklist.make(registration: registration, status: status, install: install, startedAt: startedAt,
                          agent: agent, appPath: app, lastError: lastError, workspace: "/Users/x/Developer", now: now)
}

let answersChecklistTests: [TestCase] = [
    TestCase(suite, "everything working: four ticks") {
        let c = make(status: status(), install: InstallCheck(at: 9_000, tools: true, app: app))
        expect(c.allOK, "\(c.lines.map(\.state))")
        expect(c.repos.detail.contains("6 repos"), c.repos.detail)
    },

    TestCase(suite, "a new user before anything: the helper line explains the installer, nothing is a problem") {
        let c = make()
        expect(c.helper.state == .todo && c.helper.fixes == [.showInstaller], "\(c.helper)")
        expect(c.helper.detail.contains("double-click") && c.helper.detail.contains("Done"), c.helper.detail)
        expect(!c.helper.detail.contains("Operation not permitted"), "no raw macOS error")
        expect(c.tools.state == .todo && c.repos.state == .todo)
    },

    TestCase(suite, "registration not tried yet offers Turn on first") {
        expect(make(registration: .off).helper.fixes == [.turnOn])
    },

    TestCase(suite, "tools missing: say so and offer the installer again") {
        let c = make(install: InstallCheck(at: 9_990, tools: false, app: app))
        expect(c.tools.state == .problem && c.tools.fixes == [.showInstaller], "\(c.tools)")
    },

    TestCase(suite, "installed a moment ago: starting; 30 s later with no heartbeat: hasn't started, with its last message") {
        let fresh = make(startedAt: now.addingTimeInterval(-10))
        expect(fresh.helper.state == .working, "\(fresh.helper)")
        let stuck = make(startedAt: now.addingTimeInterval(-45), lastError: "ModuleNotFoundError: No module named 'x'")
        expect(stuck.helper.state == .problem, "\(stuck.helper)")
        expect(stuck.helper.detail.contains("did not start") && stuck.helper.detail.contains("ModuleNotFoundError"), stuck.helper.detail)
    },

    TestCase(suite, "a helper from another copy of Tito is flagged") {
        let c = make(status: status(app: "/Users/x/tito-acp/.build/manual/Tito.app"))
        expect(c.helper.state == .problem && c.helper.detail.contains("different copy"), c.helper.detail)
        expect(make(status: status(app: nil)).helper.state == .ok, "a helper run from the repo isn't flagged")
    },

    TestCase(suite, "a helper waiting for approval in Login Items") {
        expect(make(registration: .needsApproval).helper.fixes == [.openLoginItems])
    },

    TestCase(suite, "the agent: key saved, no key, a missing install, the subscription") {
        expect(make(status: status()).agent.state == .ok)
        let noKey = make(status: status(), agent: .init(label: "OpenRouter (API key)", isSubscription: false, keySet: false, installProblem: nil))
        expect(noKey.agent.state == .todo && noKey.agent.detail.contains("paste your key"), noKey.agent.detail)
        let node = make(status: status(), agent: .init(label: "Gemini CLI (API key)", isSubscription: false, keySet: true,
                                                       installProblem: "Node.js isn't installed, and Gemini CLI needs it."))
        expect(node.agent.state == .problem && node.agent.detail.contains("Node.js"), node.agent.detail)
        let sub = AnswersChecklist.Agent(label: "Claude (your subscription)", isSubscription: true, keySet: nil, installProblem: nil)
        expect(make(status: status(), agent: sub).agent.state == .ok)
        expect(make(status: status(claude: .missing), agent: sub).agent.fixes == [.installClaude])
        expect(make(status: status(claude: .signedOut), agent: sub).agent.fixes == [.signInClaude])
    },

    TestCase(suite, "a repos folder waiting for, refused, or failing the helper's approval") {
        let waiting = make(status: status(repos: .init(state: "waiting", folder: "/Users/x/code"))).repos
        expect(waiting.state == .working && waiting.detail.contains("Click Allow") && waiting.fixes.isEmpty, waiting.detail)
        let refused = make(status: status(repos: .init(state: "refused", folder: "/Users/x/code"))).repos
        expect(refused.state == .problem && refused.fixes == [.chooseFolder], refused.detail)
        let wrong = make(status: status(repos: .init(state: "notAllowed", folder: "/Users/x/Library/Mail"))).repos
        expect(wrong.state == .problem && wrong.detail.contains("~/Library") && wrong.fixes == [.chooseFolder], wrong.detail)
    },

    TestCase(suite, "repos blocked by macOS: Allow access and the Privacy settings") {
        let c = make(status: status(repos: .init(state: "blocked", folder: "/Users/x/Documents/code")))
        expect(c.repos.state == .problem && c.repos.fixes == [.allowRepoAccess, .openFilesAndFolders], "\(c.repos)")
        expect(c.repos.detail.contains("Files & Folders"), c.repos.detail)
    },

    TestCase(suite, "repos folder missing, or holding no GitHub repos: choose another") {
        expect(make(status: status(repos: .init(state: "missing", folder: "/nope"))).repos.fixes == [.chooseFolder])
        let none = make(status: status(count: 0))
        expect(none.repos.state == .problem && none.repos.fixes == [.chooseFolder], "\(none.repos)")
    },

    TestCase(suite, "a helper from before 7 Dec, without the new fields, still reads as running") {
        let json = #"{"pid":1,"at":9998,"indexing":null,"indexUpdatedAt":null,"claude":"ok","repoCount":3,"lastError":null}"#
        let old = try JSONDecoder().decode(BridgeStatus.self, from: Data(json.utf8))
        expect(old.app == nil && old.repos == nil)
        let c = make(status: old)
        expect(c.helper.state == .ok && c.repos.state == .todo, "\(c.helper.state) \(c.repos.state)")
    },
]

// Setup's wizard (21 Dec), from the same checklist: steps done or not, and where it opens.
let setupProgressTests: [TestCase] = [
    TestCase("SetupProgress", "a new user opens at the microphone, with nothing done") {
        let p = SetupProgress(heardRoom: false, heardCall: false, checklist: make())
        expect(p.firstOpen == .microphone)
        expect(!p.neededDone && SetupStep.allCases.allSatisfy { !p.isDone($0) })
    },

    TestCase("SetupProgress", "reopened after the audio steps, it opens at notes, not back at the start") {
        let p = SetupProgress(heardRoom: true, heardCall: true,
                              checklist: make(install: InstallCheck(at: 9_000, tools: true, app: app)))
        expect(p.firstOpen == .notes, "\(String(describing: p.firstOpen))")
        expect(p.isDone(.microphone) && p.isDone(.callAudio))
        let parts = p.partsDone(.notes)
        expect(parts?.done == 2 && parts?.of == 3, "\(String(describing: parts))")
        expect(SetupProgress.openPart(p.parts(.notes)) == 1, "the helper is the open part")
    },

    TestCase("SetupProgress", "notes working but no repos folder: needed steps done, opens at the optional one") {
        let p = SetupProgress(heardRoom: true, heardCall: true,
                              checklist: make(status: status(repos: nil), install: InstallCheck(at: 9_000, tools: true, app: app)))
        expect(p.neededDone)
        expect(p.firstOpen == .code)
        expect(SetupStep.code.isOptional && SetupStep.notes.need == "Required for notes")
    },

    TestCase("SetupProgress", "everything done: no step left, the wizard shows its summary") {
        let p = SetupProgress(heardRoom: true, heardCall: true,
                              checklist: make(status: status(), install: InstallCheck(at: 9_000, tools: true, app: app)))
        expect(p.firstOpen == nil && p.neededDone)
        expect(SetupProgress.openPart(p.parts(.notes)) == nil)
    },

    TestCase("SetupProgress", "skipping notes says it costs notes, not only answers") {
        expect(SetupStep.notes.skipCost.contains("no notes"), SetupStep.notes.skipCost)
    },

    TestCase("SetupProgress", "a missing Node or pnpm gets the button that fixes it") {
        let node = make(agent: AnswersChecklist.Agent(label: "Claude (Anthropic API key)", isSubscription: false, keySet: true,
                                                      installProblem: "Node.js isn't installed.", installNeeds: "node"))
        expect(node.agent.fixes == [.downloadNode, .checkAgent], "\(node.agent.fixes)")
        expect(AnswersChecklist.nodeInstaller.hasPrefix("https://nodejs.org/dist/") && AnswersChecklist.nodeInstaller.hasSuffix(".pkg"))
        let pnpm = make(agent: AnswersChecklist.Agent(label: "Claude (Anthropic API key)", isSubscription: false, keySet: true,
                                                      installProblem: "pnpm isn't installed.", installNeeds: "pnpm"))
        expect(pnpm.agent.fixes == [.copyPnpmCommand, .checkAgent, .pnpmOtherWays], "\(pnpm.agent.fixes)")
        expect(pnpm.agent.detail.contains(AnswersChecklist.pnpmInstall), "the command is shown, not only copied")
        let other = make(agent: AnswersChecklist.Agent(label: "Codex", isSubscription: false, keySet: true,
                                                       installProblem: "Something else.", installNeeds: nil))
        expect(other.agent.fixes.isEmpty)
    },
]

// The agent as separate checks (21 Dec): the key, Node.js, pnpm, the connector, a test answer.
private func keyAgent(_ needs: ProviderStatus.Requirements?, keySet: Bool = true, checking: Bool = false,
                      ready: Bool? = nil, problem: String? = nil) -> AnswersChecklist.Agent {
    AnswersChecklist.Agent(label: "OpenRouter (API key)", isSubscription: false, keySet: keySet, installProblem: nil,
                           requirements: needs, checking: checking, ready: ready, problem: problem)
}

let agentChecksTests: [TestCase] = [
    TestCase("AgentChecks", "a fresh Mac: the key saved, then Node.js, pnpm and the connector each to do") {
        let c = make(status: status(), agent: keyAgent(.init(node: false, pnpm: false, connector: "missing")))
        expect(c.agentChecks.map(\.title) == ["API key", "Node.js", "pnpm", "OpenRouter's connector", "Answers"], "\(c.agentChecks.map(\.title))")
        expect(c.agentChecks.map(\.state) == [.ok, .todo, .todo, .todo, .todo], "\(c.agentChecks.map(\.state))")
        expect(c.agentChecks[0].detail == "Saved in your Keychain.")
        expect(c.agentChecks[1].fixes == [.downloadNode, .checkAgent])
        expect(c.agentChecks[2].fixes == [.copyPnpmCommand, .checkAgent, .pnpmOtherWays])
        expect(c.agent.state == .todo && c.agent.detail.contains("Node.js"), "the summary names the first thing left: \(c.agent.detail)")
    },

    TestCase("AgentChecks", "Node.js there, pnpm missing: Node ticked, pnpm open with its command") {
        let c = make(status: status(), agent: keyAgent(.init(node: true, pnpm: false, connector: "missing")))
        expect(c.agentChecks[1].state == .ok && c.agentChecks[2].state == .todo)
        expect(SetupProgress.openPart(c.agentChecks) == 2, "pnpm is the open line")
        expect(c.agentChecks[2].detail.contains(AnswersChecklist.pnpmInstall))
    },

    TestCase("AgentChecks", "installing, then checking: neither says to do anything") {
        let installing = make(status: status(), agent: keyAgent(.init(node: true, pnpm: true, connector: "installing"), checking: true))
        expect(installing.agentChecks[3].state == .working && installing.agentChecks[3].fixes.isEmpty)
        expect(installing.agentChecks[4].state == .working && installing.agentChecks[4].detail == "Checking…")
    },

    TestCase("AgentChecks", "all there and answered a test: every line ticked, the step done") {
        let c = make(status: status(), agent: keyAgent(.init(node: true, pnpm: true, connector: "installed"), ready: true))
        expect(c.agentChecks.allSatisfy { $0.state == .ok }, "\(c.agentChecks.map(\.state))")
        expect(c.agent.state == .ok)
        let p = SetupProgress(heardRoom: true, heardCall: true, checklist: c)
        expect(p.isDone(.notes) && p.partsDone(.notes)?.of == 7, "\(String(describing: p.partsDone(.notes)))")
    },

    TestCase("AgentChecks", "a failed test shows its error with Check, not a missing install") {
        let c = make(status: status(), agent: keyAgent(.init(node: true, pnpm: true, connector: "installed"), ready: false,
                                                      problem: "The key was refused (401)."))
        expect(c.agentChecks[4].state == .problem && c.agentChecks[4].detail.contains("401") && c.agentChecks[4].fixes == [.checkAgent])
    },

    TestCase("AgentChecks", "no key yet: the key line is the one to do") {
        let c = make(status: status(), agent: keyAgent(.init(node: true, pnpm: true, connector: "missing"), keySet: false))
        expect(c.agentChecks[0].state == .todo && SetupProgress.openPart(c.agentChecks) == 0)
        expect(c.agentChecks[3].fixes.isEmpty, "the connector waits for the key")
    },

    TestCase("AgentChecks", "Claude Code on your plan: installed and signed in, nothing about Node.js") {
        let sub = AnswersChecklist.Agent(label: "Claude (your subscription)", isSubscription: true, keySet: nil, installProblem: nil)
        expect(make(status: status(), agent: sub).agentChecks.map(\.title) == ["Claude Code", "Signed in"])
        expect(make(status: status(), agent: sub).agentChecks.allSatisfy { $0.state == .ok })
        expect(make(status: status(claude: .signedOut), agent: sub).agentChecks[1].fixes == [.signInClaude])
        expect(make(status: status(claude: .missing), agent: sub).agentChecks[0].fixes == [.installClaude])
    },
]

// From the third clean-account run (21 Dec): OpenRouter's missing model, and found-but-skipped repos.
let modelAndReposTests: [TestCase] = [
    TestCase("AgentChecks", "an agent with no default model gets a Model line, and Answers waits for it") {
        let needs = ProviderStatus.Requirements(node: true, pnpm: true, connector: "installed")
        let none = make(status: status(), agent: AnswersChecklist.Agent(label: "OpenRouter (API key)", isSubscription: false, keySet: true,
                                                                         installProblem: nil, requirements: needs, ready: true, model: AnswersChecklist.Agent.Model.none))
        expect(none.agentChecks.map(\.title) == ["API key", "Node.js", "pnpm", "OpenRouter's connector", "Model", "Answers"], "\(none.agentChecks.map(\.title))")
        expect(none.agentChecks[4].state == .todo && none.agentChecks[5].state == .todo, "\(none.agentChecks.map(\.state))")
        let picked = make(status: status(), agent: AnswersChecklist.Agent(label: "OpenRouter (API key)", isSubscription: false, keySet: true,
                                                                           installProblem: nil, requirements: needs, ready: true, model: .picked("Claude Sonnet")))
        expect(picked.agentChecks.allSatisfy { $0.state == .ok }, "\(picked.agentChecks.map(\.state))")
        let noModelNeeded = make(status: status(), agent: AnswersChecklist.Agent(label: "Claude (Anthropic API key)", isSubscription: false, keySet: true,
                                                                                  installProblem: nil, requirements: needs, ready: true))
        expect(!noModelNeeded.agentChecks.contains { $0.title == "Model" })
    },

    TestCase("AnswersChecklist", "a repo found but not indexed says so, with why, not 'no repos found'") {
        var skipped = status(count: 0)
        skipped.reposFound = ["slugify"]
        skipped.indexProblem = "Pick a model for OpenRouter in Tito's Settings › Answers first."
        let c = make(status: skipped)
        expect(c.repos.state == .problem && c.repos.detail.contains("Found slugify") && c.repos.detail.contains("Pick a model"), c.repos.detail)
        expect(!c.repos.detail.contains("No GitHub repos"))
        var reading = status(count: 0)
        reading.reposFound = ["slugify"]
        let r = make(status: reading)
        expect(r.repos.state == .working && r.repos.detail.contains("Found slugify"), r.repos.detail)
        var empty = status(count: 0)
        empty.reposFound = []
        expect(make(status: empty).repos.detail.contains("No GitHub repos"), "an empty folder still says so")
    },
]
