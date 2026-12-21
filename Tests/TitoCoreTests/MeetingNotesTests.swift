@testable import TitoCore
import Foundation

private func line(_ speaker: Speaker, _ start: Double, _ text: String) -> MeetingLine {
    MeetingLine(speaker: speaker, start: start, end: start + 3, text: text)
}

private func record(_ lines: [MeetingLine]) -> MeetingRecord {
    MeetingRecord(id: UUID(), title: "Standup", startedAt: Date(timeIntervalSince1970: 0), duration: 724,
                  createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0), lines: lines, answers: [])
}

private let suite = "MeetingNotes"
private let long = Array(repeating: "word", count: 60).joined(separator: " ")
private let sample = [line(.others, 5, "We ship the billing sync on Friday."), line(.others, 8, "Priya owns it."),
                      line(.me, 12, "I'll review the PR today.")]

let meetingNotesTests: [TestCase] = [
    TestCase(suite, "the request carries the whole transcript as timed turns, and the title") {
        let request = NotesBuilder.request(record(sample), hidden: [], id: "x", now: Date(timeIntervalSince1970: 0))!
        expect(request.kind == .notes)
        expect(request.selected == "[0:05] Call: We ship the billing sync on Friday. Priya owns it.\n[0:12] Room: I'll review the PR today.", request.selected)
        expect(request.context == "Standup, 12:04 long", request.context)
    },

    TestCase(suite, "the names Tito knows go with the request, for spelling people right") {
        let request = NotesBuilder.request(record(sample), hidden: [], id: "x", now: Date(), names: ["Priya", "Arjun Mehta"])!
        expect(request.names == "Priya, Arjun Mehta")
        expect(NotesBuilder.request(record(sample), hidden: [], id: "x", now: Date())!.names == nil)
    },

    TestCase(suite, "hidden repeats are left out, and an empty transcript asks for nothing") {
        let request = NotesBuilder.request(record(sample), hidden: [2], id: "x", now: Date())!
        expect(!request.selected.contains("review"))
        expect(NotesBuilder.request(record([]), hidden: [], id: "x", now: Date()) == nil)
    },

    TestCase(suite, "notes by themselves only when on and at least 50 words were said") {
        expect(!NotesBuilder.writesAutomatically(record(sample), hidden: [], enabled: true), "a short meeting")
        expect(NotesBuilder.writesAutomatically(record([line(.others, 0, long)]), hidden: [], enabled: true))
        expect(!NotesBuilder.writesAutomatically(record([line(.others, 0, long)]), hidden: [], enabled: false), "turned off")
    },

    TestCase(suite, "automatic notes only with Claude Code, which writes them with no tools") {
        let r = record([line(.others, 0, long)])
        expect(NotesBuilder.writesAutomatically(r, hidden: [], enabled: true, provider: .claudeSubscription))
        for other in Provider.allCases where other != .claudeSubscription {
            expect(!NotesBuilder.writesAutomatically(r, hidden: [], enabled: true, provider: other), other.rawValue)
        }
    },

    TestCase(suite, "the fingerprint is stable, and changes with a fix, a deletion or new words") {
        let base = NotesBuilder.fingerprint(sample)
        expect(base == NotesBuilder.fingerprint(sample))
        var fixed = sample
        fixed[1] = fixed[1].withText("Priyanka owns it.")
        expect(NotesBuilder.fingerprint(fixed) != base)
        expect(NotesBuilder.fingerprint(Array(sample.dropLast())) != base)
        expect(NotesBuilder.fingerprint(sample + [line(.me, 20, "one more")]) != base)
    },

    TestCase(suite, "notes are out of date once the transcript changes") {
        var r = record(sample)
        let notes = MeetingNotes(markdown: "**Summary**\nBilling sync ships Friday.", error: nil, createdAt: Date(),
                                 basis: NotesBuilder.fingerprint(sample), automatic: true)
        r.notes = notes
        expect(!NotesBuilder.isStale(notes, record: r, hidden: []))
        _ = r.deleteLines([2])
        expect(NotesBuilder.isStale(notes, record: r, hidden: []))
    },

    TestCase(suite, "notes survive a save and a trim, and appear in the Markdown export") {
        var r = record(sample)
        r.notes = MeetingNotes(markdown: "**Summary**\nBilling sync ships Friday.", error: nil, createdAt: Date(timeIntervalSince1970: 0),
                               basis: "abc", automatic: true)
        let saved = try! JSONDecoder().decode(MeetingRecord.self, from: JSONEncoder().encode(r))
        expect(saved.notes == r.notes)
        expect(MeetingTrim.trimmed(r, from: 0, to: 10)?.notes == r.notes)
        let md = MeetingExport.markdown(r)
        expect(md.contains("## Notes\n\n**Summary**\nBilling sync ships Friday."), md)
        expect(NotesBuilder.document(r.notes!, title: r.title)?.hasPrefix("# Notes: Standup") == true)
    },
]
