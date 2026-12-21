import Foundation
@testable import TitoCore

private let suite = "Pipeline"

private let json = #"""
{"generatedAt":"2026-11-26T12:00:00Z","windowDays":14,"prs":[
 {"repo":"acme-api","number":4169,"title":"Proposal generation as a job","state":"open","stage":"draft","author":"dev-a","bot":false,"base":"dev","head":"feat/jobs","createdAt":"2026-11-20T10:00:00Z","updatedAt":"2026-11-25T10:00:00Z","mergedAt":null,"closedAt":null,"url":"https://github.com/o/r/pull/4169"},
 {"repo":"acme-api","number":1312,"title":"Report storage","state":"open","stage":"approved","author":"dev-b","bot":false,"base":"dev","head":"feat/reports","createdAt":"2026-11-22T10:00:00Z","updatedAt":"2026-11-26T09:00:00Z","mergedAt":null,"closedAt":null,"url":"u"},
 {"repo":"acme-api","number":1345,"title":"bump source-map-js","state":"open","stage":"ready","author":"app/dependabot","bot":true,"base":"dev","head":"deps","createdAt":"2026-11-25T10:00:00Z","updatedAt":"2026-11-25T10:00:00Z","mergedAt":null,"closedAt":null,"url":"u"},
 {"repo":"acme-api","number":1204,"title":"Use the PayLedger gateway","state":"merged","stage":null,"author":"dev-a","bot":false,"base":"dev","head":"feat/gw","createdAt":"2026-11-20T10:00:00Z","updatedAt":"2026-11-24T10:00:00Z","mergedAt":"2026-11-24T10:00:00Z","closedAt":"2026-11-24T10:00:00Z","url":"u"},
 {"repo":"acme-web","number":1204,"title":"Unrelated same number","state":"open","stage":"ready","author":"dev-c","bot":false,"base":"dev","head":"x","createdAt":"2026-11-25T10:00:00Z","updatedAt":"2026-11-25T10:00:00Z","mergedAt":null,"closedAt":null,"url":"u"},
 {"repo":"acme-mobile","number":77,"title":"Dropped idea","state":"closed","stage":null,"author":"dev-d","bot":false,"base":"dev","head":"y","createdAt":"2026-11-15T10:00:00Z","updatedAt":"2026-11-23T10:00:00Z","mergedAt":null,"closedAt":"2026-11-23T10:00:00Z","url":"u"}
]}
"""#

private func snapshot() throws -> PipelineSnapshot {
    try JSONDecoder().decode(PipelineSnapshot.self, from: Data(json.utf8))
}

let pipelineTests: [TestCase] = [
    TestCase(suite, "search finds PRs by number, title, repo or author") {
        let board = try snapshot().board(repo: nil, includeBots: false)
        let byNumber = board.filtered("#1204")
        expect(byNumber.merged.map(\.number) == [1204] && byNumber.ready.map(\.repo) == ["acme-web"])
        expect(board.filtered("gateway").merged.count == 1 && board.filtered("gateway").openCount == 0)
        expect(board.filtered("DEV-D").closed.map(\.number) == [77])
        expect(board.filtered("  ") == board)
    },
    TestCase(suite, "the helper's pipeline file decodes") {
        let s = try snapshot()
        expect(s.prs.count == 6 && s.windowDays == 14)
        expect(s.prs[0].stage == .draft && s.prs[3].state == .merged)
    },

    TestCase(suite, "the board groups open work by stage, then merged, then closed; bots hidden unless asked") {
        let board = try snapshot().board(repo: nil, includeBots: false)
        expect(board.draft.map(\.number) == [4169])
        expect(board.approved.map(\.number) == [1312])
        expect(board.ready.map(\.number) == [1204], "only the acme-web #1204 is open and ready")
        expect(board.merged.map(\.number) == [1204])
        expect(board.closed.map(\.number) == [77])
        let withBots = try snapshot().board(repo: nil, includeBots: true)
        expect(withBots.ready.map(\.number).contains(1345))
    },

    TestCase(suite, "a repo's board only has that repo") {
        let board = try snapshot().board(repo: "acme-mobile", includeBots: false)
        expect(board.closed.map(\.number) == [77] && board.draft.isEmpty && board.merged.isEmpty)
    },

    TestCase(suite, "a PR number said in the meeting finds every repo's PR with that number") {
        let s = try snapshot()
        expect(s.mentioned(in: "did #1204 land?").map(\.repo).sorted() == ["acme-api", "acme-web"])
        expect(s.mentioned(in: "pull request 77 was dropped").map(\.number) == [77])
        expect(s.mentioned(in: "PR 1312 is approved").map(\.number) == [1312])
        expect(s.mentioned(in: "we spent 1204 dollars").isEmpty, "a bare number isn't a PR")
    },

    TestCase(suite, "a PR's age reads in whole days or hours") {
        let s = try snapshot()
        let now = Date(timeIntervalSince1970: 1_795_694_400) // 2026-11-26T12:00:00Z
        expect(s.prs[0].age(now: now) == "updated 1 day ago", s.prs[0].age(now: now))
        expect(s.prs[1].age(now: now) == "updated 3 hours ago", s.prs[1].age(now: now))
        expect(s.prs[3].age(now: now) == "merged 2 days ago", s.prs[3].age(now: now))
        expect(s.prs[5].age(now: now) == "closed 3 days ago", s.prs[5].age(now: now))
    },
]
