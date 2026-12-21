import Foundation
@testable import TitoCore

private let suite = "Ask"

private func standup() -> TranscriptStore {
    var store = TranscriptStore()
    let lines: [(Speaker, String, Double, Double)] = [
        (.others, "Morning everyone.", 0, 2),
        (.others, "The PayLedger sync still calls pay ledger dot com.", 100, 104),
        (.others, "So I'll add a retry there.", 104, 106),
        (.me, "Hasn't that moved to the gateway?", 107, 109),
        (.others, "Not sure.", 110, 111),
    ]
    for (speaker, text, start, end) in lines {
        store.apply(TranscriptUpdate(speaker: speaker, text: text, isFinal: true, audioStart: start, audioEnd: end, receivedAt: end + 1))
    }
    return store
}

let askTests: [TestCase] = [
    TestCase(suite, "selected lines become the question's subject, in order, with speakers") {
        let store = standup()
        let ids: Set<Int> = [store.lines[2].id, store.lines[1].id]
        let request = AskBuilder.make(kind: .check, question: nil, store: store, selected: ids, id: "q1", now: Date(timeIntervalSince1970: 0))
        expect(request.selected == "Call: The PayLedger sync still calls pay ledger dot com.\nCall: So I'll add a retry there.", request.selected)
        expect(request.kind == .check)
        expect(request.id == "q1")
    },

    TestCase(suite, "context is the nearby settled lines around the selection, without the selected ones") {
        let store = standup()
        let request = AskBuilder.make(kind: .explain, question: nil, store: store, selected: [store.lines[1].id], id: "q2", now: Date())
        expect(request.context.contains("Room: Hasn't that moved to the gateway?"), request.context)
        expect(!request.context.contains("The PayLedger sync"), "selected line repeated in context")
        // "Morning everyone." ended 98 s before the selection started: inside the 2-minute window.
        expect(request.context.contains("Morning everyone."), request.context)
    },

    TestCase(suite, "context leaves out lines more than two minutes before the selection") {
        var store = standup()
        store.apply(TranscriptUpdate(speaker: .me, text: "Next topic.", isFinal: true, audioStart: 300, audioEnd: 301, receivedAt: 302))
        let request = AskBuilder.make(kind: .explain, question: nil, store: store, selected: [store.lines[5].id], id: "q3", now: Date())
        expect(!request.context.contains("Morning everyone."), request.context)
    },

    TestCase(suite, "with nothing selected, the last two minutes are the subject") {
        var store = standup()
        store.apply(TranscriptUpdate(speaker: .me, text: "Moving on to billing.", isFinal: true, audioStart: 200, audioEnd: 202, receivedAt: 203))
        let request = AskBuilder.make(kind: .ask, question: "Who owns this?", store: store, selected: [], id: "q4", now: Date())
        expect(request.question == "Who owns this?")
        expect(!request.selected.contains("Morning everyone."), "a line from 200 s earlier was included")
        expect(request.selected.contains("Not sure."))
        expect(request.selected.contains("The PayLedger sync"))
        expect(request.selected.contains("Moving on to billing."))
    },

    TestCase(suite, "a quick question from a shortcut uses only the last 30 seconds") {
        var store = standup()
        store.apply(TranscriptUpdate(speaker: .me, text: "Moving on to billing.", isFinal: true, audioStart: 140, audioEnd: 142, receivedAt: 143))
        let request = AskBuilder.make(kind: .explain, question: nil, store: store, selected: [], id: "q6", now: Date(), window: AskBuilder.quickWindow)
        expect(AskBuilder.quickWindow == 30)
        expect(request.selected.contains("Moving on to billing."))
        // "Not sure." started at 110, 32 s before the newest audio (142): outside the window.
        expect(!request.selected.contains("Not sure."), request.selected)
    },

    TestCase(suite, "ids in the last N seconds are measured back from the newest audio") {
        let store = standup()
        let ids = store.ids(inLast: 8)
        expect(ids == Set(store.lines[2...4].map(\.id)), "\(ids)")
    },

    TestCase(suite, "a request survives a JSON round trip") {
        let store = standup()
        let request = AskBuilder.make(kind: .ask, question: "Why?", store: store, selected: [store.lines[1].id], id: "q5", now: Date(timeIntervalSince1970: 1_000))
        let data = try JSONEncoder().encode(request)
        let back = try JSONDecoder().decode(AskRequest.self, from: data)
        expect(back == request)
        let raw = String(decoding: data, as: UTF8.self)
        expect(raw.contains("\"kind\":\"ask\""), raw)
    },

    TestCase(suite, "an answer written by the bridge decodes, done or failed") {
        let done = #"{"id":"q1","status":"done","markdown":"- It moved.","seconds":14.2}"#
        let a = try JSONDecoder().decode(AskAnswer.self, from: Data(done.utf8))
        expect(a.status == .done && a.markdown == "- It moved." && a.error == nil)
        let failed = #"{"id":"q2","status":"failed","error":"claude not found"}"#
        let b = try JSONDecoder().decode(AskAnswer.self, from: Data(failed.utf8))
        expect(b.status == .failed && b.error == "claude not found" && b.markdown == nil)
    },

    TestCase(suite, "the helper's status says whether Claude Code is ready, in a form the app can word plainly") {
        let json = #"{"pid":42,"at":1000,"indexing":null,"indexUpdatedAt":900,"claude":"signedOut","repoCount":18,"lastError":"Please run /login"}"#
        let status = try JSONDecoder().decode(BridgeStatus.self, from: Data(json.utf8))
        expect(status.claude == .signedOut && status.repoCount == 18)
        let old = #"{"pid":42,"at":1000}"#
        let older = try JSONDecoder().decode(BridgeStatus.self, from: Data(old.utf8))
        expect(older.claude == nil && older.repoCount == nil, "an older helper's status must still decode")
    },

    TestCase(suite, "a streaming answer carries the text so far and what the agent is doing") {
        let json = #"{"id":"q3","status":"partial","markdown":"- **Doesn't","activity":"Reading a file","seconds":4.1}"#
        let a = try JSONDecoder().decode(AskAnswer.self, from: Data(json.utf8))
        expect(a.status == .partial && a.markdown == "- **Doesn't" && a.activity == "Reading a file")
    },

    TestCase(suite, "the bridge counts as running only while its heartbeat is fresh") {
        let json = #"{"pid":42,"at":1000,"indexing":"3/18","indexUpdatedAt":900}"#
        let status = try JSONDecoder().decode(BridgeStatus.self, from: Data(json.utf8))
        expect(status.isAlive(now: Date(timeIntervalSince1970: 1010)))
        expect(!status.isAlive(now: Date(timeIntervalSince1970: 1031)))
        expect(status.indexing == "3/18")
    },

    TestCase("Ask", "a question's bridge files are all named, so deleting its meeting removes them") {
        let n = BridgeLeftovers.names(for: "6F1C2B9A-0000-4000-8000-000000000001")
        // The app writes requests/<id>.json (via a dot-prefixed .partial); the helper claims it as
        // .working, answers into answers/<id>.json(.tmp) and files it as done/<id>.json.
        expect(n.requests == ["6F1C2B9A-0000-4000-8000-000000000001.json", "6F1C2B9A-0000-4000-8000-000000000001.json.working",
                              ".6F1C2B9A-0000-4000-8000-000000000001.json.partial"])
        expect(n.answers.contains("6F1C2B9A-0000-4000-8000-000000000001.json"))
        expect(n.done.contains("6F1C2B9A-0000-4000-8000-000000000001.json"))
        expect(n.done.contains("unreadable-6F1C2B9A-0000-4000-8000-000000000001.json.working"))
        expect(n.done.contains("stale-6F1C2B9A-0000-4000-8000-000000000001.json"))
    },

    TestCase("Ask", "deleting a meeting finds every request it made, and only those") {
        let mine = "6F1C2B9A-0000-4000-8000-0000000000AA", other = "6F1C2B9A-0000-4000-8000-0000000000BB"
        func file(_ name: String, id: String, meeting: String?, kind: AskRequest.Kind = .explain) throws -> (name: String, data: Data) {
            var request = AskRequest(id: id, kind: kind, question: nil, selected: "Call: hello", context: "", createdAt: 0)
            request.meeting = meeting
            return (name, try JSONEncoder().encode(request))
        }
        let files = [
            try file("n1.json", id: "n1", meeting: mine, kind: .notes),       // notes: the whole transcript
            try file("stale-q1.json", id: "q1", meeting: mine),               // left by a helper restart
            try file("q2.json.working", id: "q2", meeting: mine),             // still being answered
            try file("q3.json", id: "q3", meeting: other),                    // another meeting's
            try file("q4.json", id: "q4", meeting: nil),                      // made before 11 Dec
            try file("q5.json", id: "../escape", meeting: mine),              // never a path
            ("unreadable-q6.json", Data("{not json".utf8)),
        ]
        let found = BridgeLeftovers.requests(of: [mine], in: files)
        expect(found.map(\.name) == ["n1.json", "stale-q1.json", "q2.json.working"], "\(found.map(\.name))")
        expect(found.map(\.id) == ["n1", "q1", "q2"], "\(found.map(\.id))")
    },

    TestCase("Ask", "a request names its meeting only when it has one") {
        var request = AskRequest(id: "q1", kind: .ask, question: "why?", selected: "Call: hello", context: "", createdAt: 0)
        expect(!String(decoding: try JSONEncoder().encode(request), as: UTF8.self).contains("meeting"))
        request.meeting = "M"
        let json = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        expect(json.contains("\"meeting\":\"M\""), json)
    },
]
