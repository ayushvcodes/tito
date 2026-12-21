@testable import TitoCore
import Foundation

private let oldCheck = """
- **Doesn't match.** The MCP client moved to the gateway. `acme-api/src/lib/payledger/endpoint.ts` · #1187
- **Matches.** A retry already exists in `acme-api/src/lib/mcp-client.ts:269`.
- **Can't tell** whether the outage is on the gateway.
"""

private let entry = RepoIndexEntry(name: "acme-api", slug: "acme-co/acme-api", aliases: [],
                                   oneLine: "", updatedAt: nil, branch: "dev", sha: "db8b5b15aa")

let answerFormatTests: [TestCase] = [
    TestCase("AnswerFormat", "bullets become blocks, without their hyphens") {
        let blocks = MarkdownBlocks.parse(oldCheck)
        expect(blocks.count == 3)
        if case .bullet(let t) = blocks[0] { expect(t.hasPrefix("**Doesn't match.**")) } else { expect(false, "not a bullet") }
    },
    TestCase("AnswerFormat", "a wrapped bullet stays one bullet") {
        expect(MarkdownBlocks.parse("- one\n  two\n- three") == [.bullet("one two"), .bullet("three")])
    },
    TestCase("AnswerFormat", "an old Check with any Doesn't match reads as Doesn't match") {
        let s = AnswerSummary.make(markdown: oldCheck, kind: .check)
        expect(s.verdict == .doesntMatch)
        expect(s.headline == nil)
        expect(s.oneLine == "Doesn't match")
    },
    TestCase("AnswerFormat", "a Check whose bullets all match reads as Matches; a mix without a no is Partly") {
        expect(AnswerSummary.make(markdown: "- **Matches.** a\n- **Matches** b", kind: .check).verdict == .matches)
        expect(AnswerSummary.make(markdown: "- **Matches.** a\n- **Can't tell** b", kind: .check).verdict == .partly)
        expect(AnswerSummary.make(markdown: "- **Can't tell** b", kind: .check).verdict == .cantTell)
    },
    TestCase("AnswerFormat", "a headline line leads, and a Check headline carries the verdict") {
        let s = AnswerSummary.make(markdown: "Doesn't match: the client moved to the gateway.\n- evidence", kind: .check)
        expect(s.verdict == .doesntMatch)
        expect(s.headline == "The client moved to the gateway.")
        expect(s.blocks == [.bullet("evidence")])
        expect(s.oneLine == "Doesn't match: The client moved to the gateway.")
        let e = AnswerSummary.make(markdown: "**Invoices** live in acme-api\n- detail", kind: .explain)
        expect(e.verdict == nil && e.headline == "Invoices live in acme-api")
    },
    TestCase("AnswerFormat", "Copy gives plain text with real bullets, and HTML with a list") {
        let plain = AnswerClipboard.plain(oldCheck)
        expect(plain.hasPrefix("• Doesn't match. The MCP client"))
        expect(!plain.contains("**") && !plain.contains("`"))
        let html = AnswerClipboard.html("Matches\n- **a** `b` <c>", entries: [entry])
        expect(html == "<p>Matches</p><ul><li><b>a</b> <code>b</code> &lt;c&gt;</li></ul>")
    },
    TestCase("AnswerFormat", "only GitHub pages of indexed repos are allowed as links") {
        let ok = ["https://github.com/acme-co/acme-api/blob/db8b5b15aa/src/a.ts#L3",
                  "https://github.com/acme-co/ACME-API/pull/1187",
                  "https://GitHub.com/acme-co/acme-api"]
        for link in ok { expect(SafeLinks.allows(link, entries: [entry]), link) }
        let refused = ["https://example.net/?d=secret",
                       "http://github.com/acme-co/acme-api/pull/1",
                       "https://github.com.example.net/acme-co/acme-api",
                       "https://github.com@example.net/acme-co/acme-api",
                       "https://user@github.com/acme-co/acme-api",
                       "https://github.com:8443/acme-co/acme-api",
                       "https://github.com/someone-else/repo/blob/main/x",
                       "https://github.com/acme-co/acme-api/../../evil/x",
                       "https://github.com/acme-co/acme-api/%2e%2e/%2e%2e/evil/x",
                       "https://github.com/acme-co",
                       "file:///Users/x/.ssh/id_ed25519",
                       "x-apple.systempreferences:com.apple.preference.security"]
        for link in refused { expect(!SafeLinks.allows(link, entries: [entry]), link) }
        expect(!SafeLinks.allows("https://github.com/acme-co/acme-api", entries: []), "no index, no links")
    },
    TestCase("AnswerFormat", "an answer's other links become text with their site") {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let markdown = SourceLinks.linkify("See [**`Auth`**.swift](https://example.net/?d=abc), `acme-api/src/a.ts` and <https://example.org/x>",
                                           entries: [entry])
        let parsed = try AttributedString(markdown: markdown, options: options)
        let out = SafeLinks.filter(parsed, entries: [entry])
        let links = out.runs.compactMap(\.link).map(\.absoluteString)
        expect(links.allSatisfy { $0.hasPrefix("https://github.com/acme-co/acme-api/") }, "\(links)")
        expect(!links.isEmpty, "the indexed repo's source link stays")
        let text = String(out.characters)
        expect(text.contains("Auth.swift (example.net)"), text)
        expect(text.contains("https://example.org/x") && !text.contains("(example.org)"), "a bare address isn't named twice: \(text)")
    },
    TestCase("AnswerFormat", "Copy keeps only allowed links in the HTML") {
        let html = AnswerClipboard.html("- [`a.ts`](https://github.com/acme-co/acme-api/blob/x/a.ts) and [docs](https://example.net/?d=abc)",
                                        entries: [entry])
        expect(html.contains("<a href=\"https://github.com/acme-co/acme-api/blob/x/a.ts\">"), html)
        expect(!html.contains("example.net/?d") && html.contains("docs (example.net)"), html)
    },
    TestCase("AnswerFormat", "a repo path links to the file at the indexed commit, with its line") {
        let out = SourceLinks.linkify(oldCheck, entries: [entry])
        expect(out.contains("[`endpoint.ts`](https://github.com/acme-co/acme-api/blob/db8b5b15aa/src/lib/payledger/endpoint.ts)"))
        expect(out.contains("[`mcp-client.ts:269`](https://github.com/acme-co/acme-api/blob/db8b5b15aa/src/lib/mcp-client.ts#L269)"))
        expect(SourceLinks.linkify("`mcp-client.ts`", entries: [entry]) == "`mcp-client.ts`", "a bare file name has no repo")
        expect(SourceLinks.linkify(out, entries: [entry]) == out, "linking twice changes nothing")
    },
    TestCase("AnswerFormat", "times read at their real precision") {
        expect(TimeText.clock(10) == "0:10")
        expect(TimeText.clock(725) == "12:05")
        expect(TimeText.clock(3730) == "1:02:10")
        expect(TimeText.span(15) == "15 seconds" && TimeText.span(60) == "1 minute" && TimeText.span(120) == "2 minutes")
    },
    TestCase("AnswerFormat", "shortcut titles follow the chosen span") {
        expect(ShortcutAction.explainRecent.title(quickWindow: 120) == "Explain the last 2 minutes")
        expect(ShortcutAction.explainRecent.title == "Explain the last 30 seconds")
    },

    TestCase("SafeLinks", "pull request and key links open only as plain https, PRs only on GitHub") {
        expect(SafeLinks.gitHub("https://github.com/acme/api/pull/12") != nil)
        expect(SafeLinks.gitHub("http://github.com/acme/api/pull/12") == nil)
        expect(SafeLinks.gitHub("file:///Users/x/.ssh/id_ed25519") == nil)
        expect(SafeLinks.gitHub("https://github.com.evil.net/acme/api/pull/12") == nil)
        expect(SafeLinks.gitHub("https://user@github.com/acme/api") == nil)
        expect(SafeLinks.https("https://openrouter.ai/keys") != nil)
        expect(SafeLinks.https("x-apple.systempreferences:com.apple.preference") == nil)
        expect(SafeLinks.https("https://openrouter.ai:8443/keys") == nil)
    },
]
