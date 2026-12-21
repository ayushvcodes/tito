@testable import TitoCore

private let suite = "SpokenText"

private func update(_ text: String, final: Bool, start: Double) -> TranscriptUpdate {
    TranscriptUpdate(speaker: .others, text: text, isFinal: final, audioStart: start, audioEnd: start + 1, receivedAt: start + 1.2)
}

let spokenTextTests: [TestCase] = [
    TestCase(suite, "names have spoken forms") {
        expect(SpokenVocabulary.spoken("ServiceA") == "Service A")
        expect(SpokenVocabulary.spoken("acme-web") == "acme web")
        expect(SpokenVocabulary.spoken("origin/dev") == "origin dev")
        expect(SpokenVocabulary.spoken("Harbor") == nil)
        expect(SpokenVocabulary.expanded(["PayLedger", "Harbor"]) == ["PayLedger", "Pay Ledger", "Harbor"])
    },
    TestCase(suite, "spoken names in settled text become the written name") {
        let terms = ["ServiceA", "acme-web", "PayLedger", "Harbor"]
        expect(SpokenVocabulary.correct("the service A channel", terms: terms) == "the ServiceA channel")
        expect(SpokenVocabulary.correct("in acme web and pay ledger", terms: terms) == "in acme-web and PayLedger")
        expect(SpokenVocabulary.correct("we harbor it", terms: terms) == "we harbor it", "single words are left alone")
    },
    TestCase(suite, "fillers come out of settled text") {
        expect(FillerWords.strip("Um, so the invoices, uh, move to the MCP.") == "So the invoices, move to the MCP.")
        expect(FillerWords.strip("Okay. Uh, yeah, uh, please share that.") == "Okay. Yeah, please share that.")
        expect(FillerWords.strip("No fillers here.") == "No fillers here.")
    },
    // 26 Nov review: a settled-to-nothing result deleted a sentence the reader had already seen.
    TestCase(suite, "a real sentence stays when the engine settles it to nothing; a lone uh goes") {
        var store = TranscriptStore()
        store.apply(update("so the idea here is that we", final: false, start: 0))
        store.apply(update("", final: true, start: 0))
        expect(store.lines.map(\.text) == ["so the idea here is that we"])
        expect(store.lines.first?.isFinal == true)
        store.apply(update("uh", final: false, start: 2))
        store.apply(update("", final: true, start: 2))
        expect(store.lines.count == 1)
    },
]
