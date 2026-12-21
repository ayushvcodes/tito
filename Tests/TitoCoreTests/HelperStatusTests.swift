import Foundation
@testable import TitoCore

private let suite = "HelperStatus"
private let now = Date(timeIntervalSince1970: 10_000)

private func status(claude: BridgeStatus.ClaudeState? = .ok, indexing: String? = nil, repos: Int? = 18, at: Double = 9_998) -> BridgeStatus {
    BridgeStatus(pid: 1, at: at, indexing: indexing, indexUpdatedAt: 9_000, claude: claude, repoCount: repos, lastError: nil)
}

let helperStatusTests: [TestCase] = [
    TestCase(suite, "running and indexed reads as ready, with the repo count") {
        let s = HelperSummary.describe(registration: .on, status: status(), now: now)
        expect(s.headline == "Ready to answer" && s.tone == .good)
        expect(s.detail?.hasPrefix("18 repos, checked") == true, s.detail ?? "")
        expect(s.action == nil)
        expect(!s.headline.lowercased().contains("bridge") && !(s.detail ?? "").lowercased().contains("bridge"))
    },

    TestCase(suite, "while repos are being read, it says questions already work") {
        let s = HelperSummary.describe(registration: .on, status: status(indexing: "7/18"), now: now)
        expect(s.headline == "Getting ready · reading repos (7 of 18)", s.headline)
        expect(s.detail == "Questions work already, using what's ready." && s.tone == .working)
        let f = HelperSummary.describe(registration: .on, status: status(indexing: "fetching 3/18"), now: now)
        expect(f.headline == "Getting ready · updating repos (3 of 18)", f.headline)
    },

    TestCase(suite, "missing or signed-out Claude Code says exactly what to do") {
        let missing = HelperSummary.describe(registration: .on, status: status(claude: .missing), now: now)
        expect(missing.headline == "To answer questions, Tito needs Claude Code on this Mac" && missing.action == .installClaude)
        let out = HelperSummary.describe(registration: .on, status: status(claude: .signedOut), now: now)
        expect(out.headline == "Claude Code is signed out" && out.action == .signInClaude && out.tone == .problem)
    },

    TestCase(suite, "off, and waiting for macOS approval, each offer the one step that fixes it") {
        let off = HelperSummary.describe(registration: .off, status: nil, now: now)
        expect(off.headline == "Answers are off" && off.action == .turnOn && off.tone == .off)
        expect(off.detail?.contains("Transcription works either way") == true)
        let approval = HelperSummary.describe(registration: .needsApproval, status: nil, now: now)
        expect(approval.action == .openLoginItems && approval.tone == .problem)
    },

    // Seen 26 Nov: macOS refused the background item, even when signed with a developer
    // certificate; the sandbox won't open Terminal either. A sandboxed app may show a file in
    // Finder, so the fix is a one-time installer you double-click there.
    TestCase(suite, "if macOS won't register the helper, Tito shows a one-time installer in Finder") {
        let s = HelperSummary.describe(registration: .unavailable("Operation not permitted"), status: nil, now: now)
        expect(s.action == .showInstallerInFinder, "\(String(describing: s.action))")
        expect(s.action?.label == "Show the installer in Finder")
        // macOS's own error is in Diagnostics, not in the line people read (7 Dec).
        expect(s.detail?.contains("Operation not permitted") == false, s.detail ?? "")
        expect(s.detail?.contains("double-click \"Install Tito helper\"") == true, s.detail ?? "")
        expect(s.detail?.contains("starts when you log in") == true, s.detail ?? "")
        expect(!(s.detail ?? "").lowercased().contains("paste"), "no manual pasting")
    },

    TestCase(suite, "a helper started in Terminal counts as running even when the background item is off") {
        let s = HelperSummary.describe(registration: .off, status: status(), now: now)
        expect(s.headline == "Ready to answer")
    },

    TestCase(suite, "a stale heartbeat means the helper stopped") {
        let s = HelperSummary.describe(registration: .on, status: status(at: 9_000), now: now)
        expect(s.headline == "Starting Tito's helper…" && s.tone == .working, s.headline)
    },
]

// Seen 26 Nov: the background helper was refused Tito's private folder. The app and the
// helper share ~/.tito/shared instead; the app's signature allows ~/.tito/ and nothing else.
let sharedFolderTests: [TestCase] = [
    TestCase("SharedFolder", "the folder shared with the helper is ~/.tito/shared, outside the app's container") {
        expect(SharedFolder.root(home: "/Users/x") == "/Users/x/.tito/shared")
        expect(!SharedFolder.root(home: "/Users/x").contains("Library/Containers"))
    },
]
