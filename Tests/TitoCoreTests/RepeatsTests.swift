@testable import TitoCore

private func items(_ rows: [(Speaker, Double, String)]) -> [(speaker: Speaker, start: Double, text: String)] {
    rows.map { (speaker: $0.0, start: $0.1, text: $0.2) }
}

let repeatsTests: [TestCase] = [
    TestCase("Repeats", "a Room line in the call's words, reworded, is a repeat; your own words stay") {
        // From the 3 Dec 8:18 meeting, on the Mac's speakers.
        let rows = items([
            (.others, 39.3, "So that's my update."), (.me, 39.3, "So that's my tip."),
            (.others, 51.1, "Sam coordinate with Alex, Kim."), (.others, 59.1, "And, Who's the other person?"),
            (.me, 51.2, "Sam coordinate with Alex, Kim, and, Who is the other person?"),
            (.me, 78.3, "Right, okay, I'll set it up after lunch."),
        ])
        expect(Repeats.indices(rows) == [1, 4])
    },
    TestCase("Repeats", "one word is a repeat only when the call says it at the same moment") {
        let rows = items([(.others, 33.4, "Thanks."), (.me, 33.4, "Thanks."), (.me, 102.9, "Okay."), (.others, 105.1, "Okay.")])
        expect(Repeats.indices(rows) == [1])
    },
    TestCase("Repeats", "nothing is hidden without a call, or when the call is far in time") {
        expect(Repeats.indices(items([(.me, 0, "We moved the client to the gateway.")])).isEmpty)
        expect(Repeats.indices(items([(.others, 0, "So I will look into it."), (.me, 30, "So I will look into it.")])).isEmpty)
    },
]
