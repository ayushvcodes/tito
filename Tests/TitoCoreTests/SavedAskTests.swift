import Foundation
@testable import TitoCore

private let suite = "SavedAsk"

/// A meeting that ended: the same standup as the live Ask tests, saved.
private func saved() -> MeetingRecord {
    let lines = [
        MeetingLine(speaker: .others, start: 0, end: 2, text: "Morning everyone."),
        MeetingLine(speaker: .others, start: 100, end: 104, text: "The PayLedger sync still calls pay ledger dot com."),
        MeetingLine(speaker: .others, start: 104, end: 106, text: "So I'll add a retry there."),
        MeetingLine(speaker: .me, start: 107, end: 109, text: "Hasn't that moved to the gateway?"),
        MeetingLine(speaker: .others, start: 400, end: 402, text: "Anything else?"),
    ]
    let start = Date(timeIntervalSince1970: 1_764_900_000)
    return MeetingRecord(id: UUID(), title: "Standup", startedAt: start, duration: 410, createdAt: start, updatedAt: start,
                         lines: lines, answers: [])
}

let savedAskTests: [TestCase] = [
    TestCase(suite, "the selected lines are the subject, in order") {
        expect(SavedAsk.subject(saved(), selected: [2, 1], playhead: 300, window: 30) == [1, 2])
    },

    TestCase(suite, "with nothing selected, the 30 seconds before the player's position") {
        // Position 110: lines that end at or after 80 and start at or before 110.
        expect(SavedAsk.subject(saved(), selected: [], playhead: 110, window: 30) == [1, 2, 3])
    },

    TestCase(suite, "with nothing selected and the audio not played, nothing") {
        expect(SavedAsk.subject(saved(), selected: [], playhead: nil, window: 30).isEmpty)
    },

    TestCase(suite, "hidden lines and indices out of range are left out") {
        expect(SavedAsk.subject(saved(), selected: [1, 2, 9], playhead: nil, window: 30, hidden: [2]) == [1])
    },

    TestCase(suite, "the request has the lines, with speakers, and the context around them") {
        let request = SavedAsk.request(kind: .explain, record: saved(), lines: [1, 2], id: "q1", now: Date(timeIntervalSince1970: 5))
        expect(request?.selected == "Call: The PayLedger sync still calls pay ledger dot com.\nCall: So I'll add a retry there.", request?.selected ?? "nil")
        expect(request?.context == "Call: Morning everyone.\nRoom: Hasn't that moved to the gateway?", request?.context ?? "nil")
        expect(request?.kind == .explain && request?.id == "q1" && request?.createdAt == 5)
    },

    TestCase(suite, "context stops two minutes before and 30 seconds after") {
        let request = SavedAsk.request(kind: .check, record: saved(), lines: [4], id: "q2", now: Date())
        expect(request?.context == "", request?.context ?? "nil")
    },

    TestCase(suite, "no lines, no request") {
        expect(SavedAsk.request(kind: .explain, record: saved(), lines: [], id: "q3", now: Date()) == nil)
    },

    TestCase(suite, "the answer is marked as asked later and placed at the last line asked about") {
        let now = Date(timeIntervalSince1970: 1_765_000_000)
        let answer = SavedAsk.record(kind: .check, record: saved(), lines: [2, 1], id: UUID(), now: now)
        expect(answer?.askedLater == true)
        expect(answer?.askedAt == 104, "\(answer?.askedAt ?? -1)")
        expect(answer?.subject == "Call: The PayLedger sync still calls pay ledger dot com.", answer?.subject ?? "nil")
        expect(answer?.createdAt == now && answer?.markdown == nil && answer?.error == nil)
    },

    TestCase(suite, "a trim keeps the asked-later mark") {
        var r = saved()
        r.answers = [SavedAsk.record(kind: .explain, record: r, lines: [1], id: UUID(), now: Date())!]
        let trimmed = MeetingTrim.trimmed(r, from: 50, to: 300)
        expect(trimmed?.answers.first?.askedLater == true)
    },

    TestCase(suite, "exports say an answer was asked later, and when") {
        var r = saved()
        var a = SavedAsk.record(kind: .explain, record: r, lines: [1], id: UUID(), now: Date(timeIntervalSince1970: 1_765_000_000))!
        a.markdown = "It calls the old host."
        r.answers = [a]
        let text = MeetingExport.plainText(r)
        expect(text.contains("Explain about 01:40, asked later ("), text)
        expect(MeetingExport.markdown(r).contains("**Explain** about `01:40`, asked later ("), MeetingExport.markdown(r))
    },

    TestCase(suite, "an answer asked live still says at") {
        var r = saved()
        r.answers = [AnswerRecord(id: UUID(), kind: .check, subject: "x", question: nil, askedAt: 65, markdown: "ok",
                                  error: nil, seconds: 1, createdAt: Date())]
        expect(MeetingExport.plainText(r).contains("Check at 01:05: x"), MeetingExport.plainText(r))
    },
]
