@testable import TitoCore

private func said(_ speaker: Speaker, _ text: String, at start: Double) -> TranscriptUpdate {
    TranscriptUpdate(speaker: speaker, text: text, isFinal: true, audioStart: start, audioEnd: start + 2, receivedAt: 0)
}

private func store() -> TranscriptStore {
    var s = TranscriptStore()
    s.apply(said(.me, "We moved the client to the gateway.", at: 12))
    s.apply(said(.me, "It went out on Friday.", at: 15))
    s.apply(said(.others, "Does the retry still work?", at: 40))
    s.apply(said(.me, "Yes, it's in mcp-client.ts.", at: 65))
    return s
}

let transcriptClipboardTests: [TestCase] = [
    TestCase("TranscriptClipboard", "the whole transcript copies as what was said, a paragraph per turn, no times or speakers") {
        let turns = store().copiedTurns
        expect(turns.count == 3)
        expect(TranscriptClipboard.plain(turns) == """
        We moved the client to the gateway. It went out on Friday.

        Does the retry still work?

        Yes, it's in mcp-client.ts.
        """)
    },
    TestCase("TranscriptClipboard", "picked lines copy alone, and a gap starts a new turn") {
        let s = store()
        let ids = Set([s.lines[0].id, s.lines[3].id])
        expect(TranscriptClipboard.plain(s.copiedTurns(of: ids)) == "We moved the client to the gateway.\n\nYes, it's in mcp-client.ts.")
    },
    TestCase("TranscriptClipboard", "HTML is one paragraph per turn, escaped, with nothing else") {
        let html = TranscriptClipboard.html([CopiedTurn(speaker: .others, start: 3730, text: "a < b & c"),
                                             CopiedTurn(speaker: .me, start: 3735, text: "  ")])
        expect(html == "<p>a &lt; b &amp; c</p>")
    },
]
