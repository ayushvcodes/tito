import Foundation
@testable import TitoCore

private let suite = "Meetings"

private func sampleRecord(title: String = "Standup", started: Double = 1_795_600_000) -> MeetingRecord {
    var store = TranscriptStore()
    store.apply(TranscriptUpdate(speaker: .others, text: "Yesterday I finished the gateway migration.", isFinal: true, audioStart: 3, audioEnd: 6, receivedAt: 7))
    store.apply(TranscriptUpdate(speaker: .me, text: "Has the Beacon panel stopped loading everything?", isFinal: true, audioStart: 65, audioEnd: 68, receivedAt: 69))
    store.apply(TranscriptUpdate(speaker: .me, text: "and the", isFinal: false, audioStart: 69, audioEnd: 70, receivedAt: 70))
    let answer = AnswerRecord(
        id: UUID(), kind: .check, subject: "Call: Yesterday I finished the gateway migration.", question: nil,
        askedAt: 8, markdown: "- **Matches.** PayLedger goes through the gateway (#1204).", error: nil, seconds: 12.3,
        createdAt: Date(timeIntervalSince1970: started + 8)
    )
    return MeetingRecord.make(
        title: title, startedAt: Date(timeIntervalSince1970: started), duration: 125,
        store: store, answers: [answer], now: Date(timeIntervalSince1970: started + 125)
    )
}

let meetingTests: [TestCase] = [
    TestCase(suite, "a new database records its schema version") {
        let db = try MeetingStore(path: ":memory:")
        expect(try db.schemaVersion() == MeetingStore.currentSchema)
    },
    TestCase(suite, "a meeting keeps settled lines only, each with its speaker and time") {
        let record = sampleRecord()
        expect(record.lines.count == 2)
        expect(record.lines[1].speaker == .me && record.lines[1].start == 65)
    },

    TestCase(suite, "records are ready for cloud sync later: their own IDs and times, no file paths") {
        let record = sampleRecord()
        let json = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
        expect(record.createdAt == record.updatedAt)
        expect(!json.contains("/Users/") && !json.contains("file://"), json)
        expect(record.answers[0].id != record.id)
    },

    TestCase(suite, "saved meetings list newest first, with their answer counts") {
        let db = try MeetingStore(path: ":memory:")
        try db.save(sampleRecord(title: "Older", started: 1_795_500_000))
        try db.save(sampleRecord(title: "Newer", started: 1_795_600_000))
        let list = try db.list()
        expect(list.map(\.title) == ["Newer", "Older"])
        expect(list[0].answerCount == 1)
    },

    TestCase(suite, "a meeting loads back exactly as saved") {
        let db = try MeetingStore(path: ":memory:")
        let record = sampleRecord()
        try db.save(record)
        expect(try db.load(record.id) == record)
    },

    TestCase(suite, "saving again updates the same meeting instead of adding one") {
        let db = try MeetingStore(path: ":memory:")
        var record = sampleRecord()
        try db.save(record)
        record.title = "Standup, Tuesday"
        try db.save(record)
        let list = try db.list()
        expect(list.count == 1 && list[0].title == "Standup, Tuesday")
    },

    TestCase(suite, "search finds a meeting by words in its transcript, its answers or its title, ignoring case") {
        let db = try MeetingStore(path: ":memory:")
        try db.save(sampleRecord(title: "Standup", started: 1_795_500_000))
        var other = sampleRecord(title: "Planning", started: 1_795_600_000)
        other.lines = [MeetingLine(speaker: .others, start: 1, end: 2, text: "Invoices for Q1.")]
        other.answers = []
        try db.save(other)
        expect(try db.search("beacon").map(\.title) == ["Standup"])
        expect(try db.search("#1204 gateway").map(\.title) == ["Standup"])
        expect(try db.search("invo").map(\.title) == ["Planning"], "prefix search")
        expect(try db.search("planning").map(\.title) == ["Planning"])
    },

    TestCase(suite, "search text with quotes or symbols doesn't break the query") {
        let db = try MeetingStore(path: ":memory:")
        try db.save(sampleRecord())
        expect(try db.search("\"beacon\" AND (").map(\.title) == ["Standup"])
        expect(try db.search("   ").isEmpty)
    },

    TestCase(suite, "a deleted meeting is gone from the list and from search") {
        let db = try MeetingStore(path: ":memory:")
        let record = sampleRecord()
        try db.save(record)
        try db.delete(record.id)
        expect(try db.list().isEmpty)
        expect(try db.search("beacon").isEmpty)
        expect(try db.load(record.id) == nil)
    },

    TestCase(suite, "Markdown export has the title, the answers and the transcript grouped by speaker") {
        let md = MeetingExport.markdown(sampleRecord())
        expect(md.hasPrefix("# Standup"), md)
        expect(md.contains("## Answers"))
        expect(md.contains("**Check** at `00:08`"), md)
        expect(md.contains("PayLedger goes through the gateway (#1204)."))
        expect(md.contains("`01:05` **Room:** Has the Beacon panel stopped loading everything?"), md)
        expect(!md.contains("and the"))
    },

    TestCase(suite, "plain-text export has the same content with no Markdown marks") {
        let text = MeetingExport.plainText(sampleRecord())
        expect(text.contains("Check at 00:08"), text)
        expect(text.contains("Matches. PayLedger goes through the gateway (#1204)."), text)
        expect(text.contains("01:05 Room: Has the Beacon panel"), text)
        expect(!text.contains("**") && !text.contains("`") && !text.contains("# "), text)
    },

    TestCase(suite, "export file names come from the title and date, safe for any disk") {
        let name = MeetingExport.fileName(sampleRecord(title: "Standup: PayLedger / Beacon"), ext: "pdf")
        expect(name.hasSuffix(".pdf") && !name.contains("/") && !name.contains(":"), name)
        expect(name.contains("Standup"), name)
    },

    TestCase(suite, "trimming keeps the stretch asked for, and the meeting starts at 0:00 again") {
        // 5 minutes of nothing, a short conversation, then listening left on for 11 minutes.
        let started = Date(timeIntervalSince1970: 1_796_400_000)
        let answer = AnswerRecord(id: UUID(), kind: .check, subject: "Call: retry", question: nil, askedAt: 335,
                                  markdown: "Matches", error: nil, seconds: 9, createdAt: started)
        var r = MeetingRecord(id: UUID(), title: "Sync", startedAt: started, duration: 1_000, createdAt: started, updatedAt: started,
                              lines: [MeetingLine(speaker: .others, start: 300, end: 320, text: "Does the retry work?"),
                                      MeetingLine(speaker: .me, start: 330, end: 340, text: "Yes, since Monday.")],
                              answers: [answer])
        r.fixes = [TranscriptFix(from: "retro", to: "retry", speaker: .others, start: 300, everywhere: false)]

        guard let s = MeetingTrim.suggestion(r) else { return expect(false, "silence on both sides: a trim is offered") }
        expect(s.from == 295 && s.to == 345, "\(s)")

        guard let t = MeetingTrim.trimmed(r, from: s.from, to: s.to) else { return expect(false, "nothing kept") }
        expect(t.duration == 50 && t.startedAt == started.addingTimeInterval(295))
        expect(t.lines.map(\.start) == [5, 35] && t.lines.map(\.end) == [25, 45], "\(t.lines)")
        expect(t.answers.first?.askedAt == 40 && t.answers.first?.id == answer.id)
        expect(t.fixes?.first?.start == 5)
        expect(MeetingTrim.suggestion(t) == nil, "nothing left to offer")

        let cut = MeetingTrim.trimmed(r, from: 325, to: 1_000)
        expect(cut?.lines.count == 1 && cut?.answers.count == 1, "the first line, before the cut, goes")
        expect(MeetingTrim.trimmed(r, from: 500, to: 400) == nil, "an empty range keeps nothing")
    },

    TestCase(suite, "each audio stream is cut at its own offset, so the two stay in step") {
        // Call audio began 0.4 s into the meeting and runs 999.6 s; Room began at 1.2 s.
        let call = MeetingTrim.streamCut(offset: 0.4, length: 999.6, from: 295, to: 345)
        expect(call.map { abs($0.fileStart - 294.6) < 1e-9 && abs($0.fileEnd - 344.6) < 1e-9 && $0.newOffset == 0 } == true, "\(String(describing: call))")
        // A stream that starts after the kept stretch begins keeps its lead.
        let late = MeetingTrim.streamCut(offset: 300, length: 100, from: 295, to: 345)
        expect(late.map { $0.fileStart == 0 && $0.fileEnd == 45 && $0.newOffset == 5 } == true, "\(String(describing: late))")
        expect(MeetingTrim.streamCut(offset: 400, length: 100, from: 295, to: 345) == nil, "entirely outside")
    },

    TestCase(suite, "no trim is offered when the conversation fills the meeting") {
        let started = Date(timeIntervalSince1970: 1_796_400_000)
        let r = MeetingRecord(id: UUID(), title: "Sync", startedAt: started, duration: 400, createdAt: started, updatedAt: started,
                              lines: [MeetingLine(speaker: .others, start: 10, end: 300, text: "…")], answers: [])
        expect(MeetingTrim.suggestion(r) == nil, "100 s after the last words is under 2 minutes")
    },

    TestCase(suite, "the meetings list sorts and filters, ties staying newest first") {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_796_457_600)          // Sat 5 Dec 2026, 00:00 UTC
        func meeting(_ hoursAgo: Double, minutes: Double, questions: Int) -> MeetingSummary {
            MeetingSummary(id: UUID(), title: "\(hoursAgo)", startedAt: now.addingTimeInterval(-hoursAgo * 3_600 + 60),
                           duration: minutes * 60, answerCount: questions)
        }
        let today = meeting(0, minutes: 10, questions: 0)
        let yesterday = meeting(24, minutes: 45, questions: 3)
        let lastMonth = meeting(24 * 40, minutes: 45, questions: 1)
        let all = [lastMonth, today, yesterday]
        let sizes = [today.id: 4_000_000, yesterday.id: 31_000_000] as [UUID: Int64]
        func ids(_ sort: MeetingSort, _ filter: MeetingFilter = MeetingFilter()) -> [UUID] {
            MeetingListing.apply(all, sizes: sizes, sort: sort, filter: filter, now: now, calendar: utc).map(\.id)
        }
        expect(ids(.newest) == [today.id, yesterday.id, lastMonth.id])
        expect(ids(.oldest) == [lastMonth.id, yesterday.id, today.id])
        expect(ids(.longest) == [yesterday.id, lastMonth.id, today.id], "45 min twice: the newer first")
        expect(ids(.largestAudio) == [yesterday.id, today.id, lastMonth.id])
        expect(ids(.mostQuestions) == [yesterday.id, lastMonth.id, today.id])
        expect(ids(.newest, MeetingFilter(period: .today)) == [today.id])
        expect(ids(.newest, MeetingFilter(withAudio: true)) == [today.id, yesterday.id], "no saved audio, left out")
        expect(ids(.newest, MeetingFilter(withQuestions: true)) == [yesterday.id, lastMonth.id])
        expect(!MeetingFilter().isActive && MeetingFilter(period: .week).isActive)
    },

    TestCase(suite, "audio sizes read as people say them") {
        expect(ByteText.size(15_800_000) == "15.8 MB", ByteText.size(15_800_000))
        expect(ByteText.size(1_200_000_000) == "1.2 GB", ByteText.size(1_200_000_000))
    },

    TestCase(suite, "the list pages 25 meetings at a time") {
        typealias P = MeetingPaging
        expect(P.pageCount(0) == 1 && P.pageCount(25) == 1 && P.pageCount(26) == 2 && P.pageCount(60) == 3)
        expect(P.range(page: 0, total: 0) == 0..<0)
        expect(P.range(page: 1, total: 60) == 25..<50)
        expect(P.range(page: 2, total: 60) == 50..<60, "the last page holds the rest")
        expect(P.range(page: 9, total: 60) == 50..<60, "a page past the end shows the last one")
        expect(P.page(of: 0) == 0 && P.page(of: 24) == 0 && P.page(of: 25) == 1 && P.page(of: 59) == 2)
        expect(P.clamp(4, total: 30) == 1, "meetings deleted under the page")
        expect(P.rangeText(page: 1, total: 60) == "26–50 of 60", P.rangeText(page: 1, total: 60))
        expect(P.rangeText(page: 0, total: 0) == "No meetings")
    },

    TestCase(suite, "the page row fits the sidebar whatever the count") {
        func row(_ current: Int, _ count: Int) -> String {
            MeetingPaging.items(current: current, count: count).map {
                switch $0 { case .page(let n): "\(n + 1)"; case .gap: "…" }
            }.joined(separator: " ")
        }
        expect(row(0, 1) == "1")
        expect(row(2, 7) == "1 2 3 4 5 6 7", row(2, 7))
        expect(row(0, 25) == "1 2 3 4 5 … 25", row(0, 25))
        expect(row(3, 25) == "1 2 3 4 5 … 25", row(3, 25))
        expect(row(4, 25) == "1 … 4 5 6 … 25", row(4, 25))
        expect(row(20, 25) == "1 … 20 21 22 … 25", row(20, 25))
        expect(row(24, 25) == "1 … 21 22 23 24 25", row(24, 25))
        expect(row(4, 8) == "1 … 4 5 6 7 8", row(4, 8))
        let gaps = MeetingPaging.items(current: 10, count: 25).filter { if case .gap = $0 { true } else { false } }
        expect(Set(gaps).count == 2, "two gaps, told apart for ForEach")
    },

    TestCase(suite, "the store counts meetings without loading them") {
        let store = try MeetingStore(path: ":memory:")
        expect(try store.count() == 0)
        for i in 0..<3 {
            let lines = TranscriptStore()
            try store.save(MeetingRecord.make(id: UUID(), title: "M\(i)", startedAt: Date(), duration: 60,
                                              store: lines, answers: [], now: Date()))
        }
        expect(try store.count() == 3)
    },

    TestCase(suite, "each meeting is a folder named by when it started") {
        let utc = TimeZone(identifier: "UTC")!
        let start = Date(timeIntervalSince1970: 1_765_202_700)  // 2025-12-08 14:05 UTC
        expect(MeetingFolders.name(startedAt: start, taken: [], timeZone: utc) == "2025-12-08 14.05",
               MeetingFolders.name(startedAt: start, taken: [], timeZone: utc))
        expect(MeetingFolders.name(startedAt: start, taken: ["2025-12-08 14.05"], timeZone: utc) == "2025-12-08 14.05 (2)")
        expect(MeetingFolders.name(startedAt: start, taken: ["2025-12-08 14.05", "2025-12-08 14.05 (2)"], timeZone: utc) == "2025-12-08 14.05 (3)")
    },

    TestCase(suite, "meeting.json finds the folder again, and audio is told apart from the transcript") {
        let info = MeetingFolders.Info(id: UUID(), title: "Standup", startedAt: Date(timeIntervalSince1970: 1_765_202_700), duration: 61)
        expect(MeetingFolders.decode(try MeetingFolders.encode(info)) == info)
        expect(MeetingFolders.decode(Data("not json".utf8)) == nil)
        for name in ["room.m4a", "call.m4a", "room.json", "call.json", "original-20261208T140500Z"] {
            expect(MeetingFolders.isAudio(name), name)
        }
        for name in ["transcript.md", "meeting.json", "transcript-before-20261208T140500Z.json"] {
            expect(!MeetingFolders.isAudio(name), name)
        }
    },
]
