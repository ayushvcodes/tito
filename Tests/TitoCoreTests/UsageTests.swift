@testable import TitoCore
import Foundation

private func d(_ s: String) -> Decimal { UsageText.decimal(s)! }

let usageTests: [TestCase] = [
    TestCase("Usage", "precision comes from the smallest value, so nothing reads as $0.00") {
        expect(UsageText.dollars([d("0.0412")]) == ["$0.0412"])
        expect(UsageText.dollars([d("0.0000675")]) == ["$0.0000675"])
        expect(UsageText.dollars([d("0.31"), d("2.0473")]) == ["$0.310", "$2.047"])
        expect(UsageText.dollars([d("12.5"), d("140.25")]) == ["$12.50", "$140.25"], "large values keep cents")
        expect(UsageText.dollars([d("0"), d("1.5")]) == ["$0", "$1.50"], "zero doesn't set the precision")
        expect(UsageText.dollars([d("1234.5")]) == ["$1,234.50"])
    },
    TestCase("Usage", "an answer's worth reads in words, and is absent without a cost") {
        expect(UsageText.worth("0.04123456") == "worth $0.0412")
        expect(UsageText.worth(nil) == nil)
        expect(UsageText.worth("not a number") == nil)
        expect(UsageText.worth("0.21", estimated: true) == "worth at least $0.210 (estimated)")
    },
    TestCase("Usage", "an answer saved with its cost keeps it; one saved before has none") {
        var record = AnswerRecord(id: UUID(), kind: .check, subject: "Call: x", question: nil, askedAt: 12,
                                  markdown: "Matches", error: nil, seconds: 4, createdAt: Date(timeIntervalSince1970: 0))
        record.cost = "0.0412"
        record.costEstimated = true
        let back = try JSONDecoder().decode(AnswerRecord.self, from: try JSONEncoder().encode(record))
        expect(back.cost == "0.0412" && back.costEstimated == true)
        let old = #"{"id": "\#(UUID().uuidString)", "kind": "check", "subject": "s", "askedAt": 1, "createdAt": 0}"#
        let before = try JSONDecoder().decode(AnswerRecord.self, from: Data(old.utf8))
        expect(before.cost == nil && before.costEstimated == nil)
    },
    TestCase("Usage", "a summary from an older helper, without estimates, still decodes") {
        let json = #"{"periods": [{"label": "Today", "answers": 1, "refreshes": 0, "failed": 0, "answersCost": "0.1", "refreshesCost": "0", "cost": "0.1"}], "since": null, "costBasis": null, "updatedAt": 0}"#
        let s = try JSONDecoder().decode(UsageSummary.self, from: Data(json.utf8))
        expect(s.periods[0].estimatedCost == nil && s.periods[0].unpriced == nil)
    },
    TestCase("Usage", "the helper's summary decodes") {
        let json = """
        {"periods": [{"label": "Today", "answers": 6, "refreshes": 3, "failed": 0, "answersCost": "0.24", "refreshesCost": "0.07", "cost": "0.31"}],
         "since": "2026-11-27T18:40:00+05:30", "costBasis": "list", "updatedAt": 1795000000.0}
        """
        let s = try JSONDecoder().decode(UsageSummary.self, from: Data(json.utf8))
        expect(s.periods.first?.answers == 6 && s.periods.first?.cost == "0.31" && s.costBasis == "list")
    },
    TestCase("Usage", "an answer from an older helper, with no cost, still decodes") {
        let old = #"{"id": "a", "status": "done", "markdown": "x", "seconds": 4.2}"#
        let a = try JSONDecoder().decode(AskAnswer.self, from: Data(old.utf8))
        expect(a.cost == nil && a.seconds == 4.2)
        let new = #"{"id": "a", "status": "done", "markdown": "x", "seconds": 4.2, "cost": "0.0412"}"#
        expect(try JSONDecoder().decode(AskAnswer.self, from: Data(new.utf8)).cost == "0.0412")
    },
]
