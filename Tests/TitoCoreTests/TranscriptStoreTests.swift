@testable import TitoCore

private func update(
    _ speaker: Speaker, _ text: String, final: Bool,
    start: Double, end: Double, received: Double = 0
) -> TranscriptUpdate {
    TranscriptUpdate(
        speaker: speaker, text: text, isFinal: final,
        audioStart: start, audioEnd: end, receivedAt: received
    )
}

private let suite = "TranscriptStore"

let transcriptStoreTests: [TestCase] = [
    TestCase(suite, "a volatile result shows as one unfinished line") {
        var store = TranscriptStore()
        store.apply(update(.others, "the media", final: false, start: 0, end: 0.8))
        expect(store.lines.count == 1)
        expect(store.lines[0].text == "the media")
        expect(store.lines[0].isFinal == false)
        expect(store.lines[0].speaker == .others)
    },

    TestCase(suite, "a newer volatile result replaces the older one instead of adding a line") {
        var store = TranscriptStore()
        store.apply(update(.others, "the media", final: false, start: 0, end: 0.8))
        store.apply(update(.others, "the PayLedger sync", final: false, start: 0, end: 1.4))
        expect(store.lines.count == 1)
        expect(store.lines[0].text == "the PayLedger sync")
    },

    TestCase(suite, "a final result takes the volatile line's place and closes it") {
        var store = TranscriptStore()
        store.apply(update(.others, "the PayLedger sync", final: false, start: 0, end: 1.4))
        store.apply(update(.others, "The PayLedger sync still calls it.", final: true, start: 0, end: 2.0))
        expect(store.lines.count == 1)
        expect(store.lines[0].text == "The PayLedger sync still calls it.")
        expect(store.lines[0].isFinal)
    },

    TestCase(suite, "volatile text after a final starts a new unfinished line") {
        var store = TranscriptStore()
        store.apply(update(.me, "Done with the gateway.", final: true, start: 0, end: 1.5))
        store.apply(update(.me, "next I", final: false, start: 1.6, end: 2.0))
        expect(store.lines.count == 2)
        expect(store.lines[1].text == "next I")
        expect(store.lines[1].isFinal == false)
    },

    TestCase(suite, "two speakers keep separate unfinished lines") {
        var store = TranscriptStore()
        store.apply(update(.me, "I think", final: false, start: 0, end: 0.5))
        store.apply(update(.others, "the outage", final: false, start: 0.2, end: 0.9))
        store.apply(update(.me, "I think so", final: false, start: 0, end: 0.9))
        expect(store.lines.count == 2)
        expect(store.lines.first { $0.speaker == .me }?.text == "I think so")
        expect(store.lines.first { $0.speaker == .others }?.text == "the outage")
    },

    // Regression, 25 Nov 2026: settled sentences used to be glued onto the line above,
    // which removed the line the reader was looking at. This replays the order the speech
    // engine produced for a recorded standup: volatile text, then its final, one sentence at a time.
    TestCase(suite, "a line never disappears, and a settled line never changes") {
        var store = TranscriptStore()
        let sentences: [(String, Double, Double)] = [
            ("Morning, everyone.", 0.03, 1.11),
            ("Yesterday, I finished the gateway migration for pay ledger.", 1.11, 4.95),
            ("Today, I'm looking at the Beacon panel.", 4.95, 7.83),
            ("It still loads every customer.", 7.83, 9.81),
            ("No blockers from me.", 9.81, 11.67),
            ("Okay, next.", 12.87, 15.09),
        ]
        var seenIDs: Set<Int> = []
        var settled: [Int: String] = [:]
        for (text, start, end) in sentences {
            store.apply(update(.others, String(text.prefix(8)), final: false, start: start, end: start + 0.5))
            store.apply(update(.others, text, final: true, start: start, end: end))
            let ids = Set(store.lines.map(\.id))
            expect(seenIDs.isSubset(of: ids), "a line disappeared after \"\(text)\"")
            for line in store.lines where line.isFinal {
                if let before = settled[line.id] { expect(before == line.text, "settled line \(line.id) changed") }
                settled[line.id] = line.text
            }
            seenIDs.formUnion(ids)
        }
        expect(store.lines.map(\.text) == sentences.map(\.0))
    },

    TestCase(suite, "each settled sentence keeps its own line, even with no pause") {
        var store = TranscriptStore()
        store.apply(update(.others, "The sync calls PayLedger.", final: true, start: 0, end: 2.0))
        store.apply(update(.others, "I'll add a retry.", final: true, start: 2.0, end: 4.0))
        expect(store.lines.count == 2)
    },

    TestCase(suite, "a final with only whitespace clears the unfinished line and adds nothing") {
        var store = TranscriptStore()
        store.apply(update(.me, "uh", final: false, start: 0, end: 0.3))
        store.apply(update(.me, "  ", final: true, start: 0, end: 0.4))
        expect(store.lines.isEmpty)
    },

    // Seen live, 25 Nov 2026: a silent "Others" stream produced a final result of just ".".
    TestCase(suite, "a result with no letters or digits is treated as empty") {
        var store = TranscriptStore()
        store.apply(update(.others, ".", final: false, start: 0, end: 0.3))
        expect(store.lines.isEmpty, "volatile punctuation made a line")
        store.apply(update(.others, " . ", final: true, start: 0, end: 0.4))
        expect(store.lines.isEmpty, "final punctuation made a line")
        store.apply(update(.others, "OK.", final: true, start: 1, end: 1.4))
        expect(store.lines.map(\.text) == ["OK."])
        store.apply(update(.others, "hm", final: false, start: 2, end: 2.3))
        store.apply(update(.others, ".", final: false, start: 2, end: 2.5))
        expect(store.lines.map(\.text) == ["OK."], "an unfinished line went blank instead of away")
    },

    TestCase(suite, "line ids stay stable when a volatile line becomes final") {
        var store = TranscriptStore()
        store.apply(update(.me, "hello", final: false, start: 0, end: 0.5))
        let id = store.lines[0].id
        store.apply(update(.me, "Hello.", final: true, start: 0, end: 0.6))
        expect(store.lines[0].id == id)
    },

    TestCase(suite, "the speaker label shows on the first line and whenever the speaker changes") {
        var store = TranscriptStore()
        store.apply(update(.others, "Any blockers?", final: true, start: 0, end: 1))
        store.apply(update(.others, "Anyone?", final: true, start: 1, end: 2))
        store.apply(update(.me, "None.", final: true, start: 2, end: 3))
        store.apply(update(.others, "Great.", final: true, start: 3, end: 4))
        expect(store.lines.indices.map { store.startsTurn(at: $0) } == [true, false, true, true])
    },

    TestCase(suite, "turns group consecutive settled lines by the same speaker, leaving out unfinished text") {
        var store = TranscriptStore()
        store.apply(update(.others, "Any blockers?", final: true, start: 3, end: 4))
        store.apply(update(.others, "Anyone?", final: true, start: 4, end: 5))
        store.apply(update(.me, "None.", final: true, start: 6, end: 7))
        store.apply(update(.me, "and the", final: false, start: 7, end: 8))
        let turns = store.turns
        expect(turns.count == 2)
        expect(turns[0].speaker == .others && turns[0].start == 3 && turns[0].text == "Any blockers? Anyone?")
        expect(turns[1].speaker == .me && turns[1].text == "None.")
    },
]
