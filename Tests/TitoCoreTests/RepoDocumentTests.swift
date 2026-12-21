@testable import TitoCore

private let suite = "RepoDocument"

private let entry = """
# acme-api

## What people call it
- orders API
- Harbor MCP

## What it holds
The MCP server behind CartRunner.
It runs the order lifecycle.

## Architecture
- **Server:** Next.js routes in `src/app`.

## Last 20 key decisions
- **#1204** (2026-11-24) Use the PayLedger gateway.
- **#1190** (2026-11-20) Gateway is the default host.
"""

let repoDocumentTests: [TestCase] = [
    TestCase(suite, "an entry splits into its title and sections, in order") {
        let doc = RepoDocument(markdown: entry)
        expect(doc.title == "acme-api")
        expect(doc.sections.map(\.heading) == ["What people call it", "What it holds", "Architecture", "Last 20 key decisions"])
    },

    TestCase(suite, "bullets and paragraphs are told apart, with the bullet marker removed") {
        let doc = RepoDocument(markdown: entry)
        let holds = doc.sections[1].blocks
        expect(holds == [.paragraph("The MCP server behind CartRunner. It runs the order lifecycle.")], "\(holds)")
        let decisions = doc.sections[3].blocks
        expect(decisions.first == .bullet("**#1204** (2026-11-24) Use the PayLedger gateway."), "\(decisions)")
        expect(decisions.count == 2)
    },

    TestCase(suite, "text before the first section and a missing title don't break it") {
        let doc = RepoDocument(markdown: "Intro line.\n\n## Architecture\n- one")
        expect(doc.title == nil)
        expect(doc.sections.map(\.heading) == ["Architecture"])
    },
]
