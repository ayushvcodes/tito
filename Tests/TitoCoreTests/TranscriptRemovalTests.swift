@testable import TitoCore
import Foundation

private func line(_ speaker: Speaker, _ start: Double, _ text: String, length: Double = 3) -> MeetingLine {
    MeetingLine(speaker: speaker, start: start, end: start + length, text: text)
}

private func record(_ lines: [MeetingLine]) -> MeetingRecord {
    MeetingRecord(id: UUID(), title: "t", startedAt: Date(timeIntervalSince1970: 0), duration: 60,
                  createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0), lines: lines, answers: [])
}

private let suite = "TranscriptRemoval"
private let sample = [line(.others, 0, "Hello all"), line(.others, 3, "the salary numbers are"),
                      line(.me, 7, "let's not"), line(.others, 10, "fine, moving on")]

let transcriptRemovalTests: [TestCase] = [
    TestCase(suite, "deleting lines records speaker and times, never the words") {
        var r = record(sample)
        let deleted = r.deleteLines([1])
        expect(r.lines.map(\.text) == ["Hello all", "let's not", "fine, moving on"])
        expect(deleted?.count == 1 && r.removals == [TranscriptRemoval(speaker: .others, start: 3, end: 6)])
        let saved = String(decoding: try! JSONEncoder().encode(r.removals), as: UTF8.self)
        expect(!saved.contains("salary"), "the removal holds no words: \(saved)")
    },

    TestCase(suite, "a rebuild from the same live text leaves deleted lines out again") {
        var r = record(sample)
        _ = r.deleteLines([1, 2])
        var rebuilt = sample
        TranscriptRemoval.apply(r.removals ?? [], to: &rebuilt)
        expect(rebuilt.map(\.text) == ["Hello all", "fine, moving on"])
    },

    TestCase(suite, "a rebuild from the audio drops the new lines whose middle is in the stretch, for that speaker only") {
        var r = record(sample)
        _ = r.deleteLines([1])  // others, 3...6
        var fromAudio = [line(.others, 0, "Hello all", length: 3.4), line(.others, 3.4, "the salary", length: 1.2),
                         line(.others, 4.6, "numbers are", length: 1.6), line(.me, 4, "mm", length: 1),
                         line(.others, 6.2, "fine", length: 3)]
        TranscriptRemoval.apply(r.removals ?? [], to: &fromAudio)
        expect(fromAudio.map(\.text) == ["Hello all", "mm", "fine"], "\(fromAudio.map(\.text))")
    },

    TestCase(suite, "a neighbour starting right where the deleted line ended stays") {
        var lines = [line(.others, 3, "deleted"), line(.others, 6, "next", length: 0.4)]
        TranscriptRemoval.apply([TranscriptRemoval(speaker: .others, start: 3, end: 6)], to: &lines)
        expect(lines.map(\.text) == ["next"])
    },

    TestCase(suite, "undo puts the lines back in their places and forgets the removals") {
        var r = record(sample)
        let deleted = r.deleteLines([0, 2])!
        r.undoDelete(deleted)
        expect(r.lines == sample)
        expect(r.removals == nil)
    },

    TestCase(suite, "undo of one deletion keeps an earlier one") {
        var r = record(sample)
        _ = r.deleteLines([3])
        let second = r.deleteLines([0])!
        r.undoDelete(second)
        expect(r.lines.map(\.text) == ["Hello all", "the salary numbers are", "let's not"])
        expect(r.removals?.count == 1)
    },

    TestCase(suite, "indices that aren't lines delete nothing") {
        var r = record(sample)
        expect(r.deleteLines([9]) == nil && r.lines == sample && r.removals == nil)
    },

    TestCase(suite, "a turn is the consecutive visible lines by one speaker") {
        let r = record(sample)
        expect(r.turnGroups() == [[0, 1], [2], [3]])
        expect(r.turnGroups(hidden: [2]) == [[0, 1, 3]], "a hidden line between joins the turns, as shown")
    },

    TestCase(suite, "trimming keeps removals inside the kept stretch, moved to the new clock") {
        var r = record(sample)
        _ = r.deleteLines([0, 3])  // 0...3 and 10...13
        let trimmed = MeetingTrim.trimmed(r, from: 5, to: 20)!
        expect(trimmed.removals == [TranscriptRemoval(speaker: .others, start: 5, end: 8)])
    },

    TestCase(suite, "a meeting saved before removals existed still loads") {
        let old = #"{"id":"7C2F7E3A-1111-4C35-9C2A-6B1C6E2B5F10","title":"t","startedAt":0,"duration":60,"createdAt":0,"updatedAt":0,"lines":[],"answers":[]}"#
        let r = try? JSONDecoder().decode(MeetingRecord.self, from: Data(old.utf8))
        expect(r != nil && r?.removals == nil)
    },

    TestCase(suite, "the live transcript deletes settled lines only, and undo restores them in place") {
        var store = TranscriptStore()
        for (i, text) in ["one", "two", "three"].enumerated() {
            store.apply(TranscriptUpdate(speaker: .others, text: text, isFinal: true,
                                         audioStart: Double(i * 5), audioEnd: Double(i * 5 + 3), receivedAt: 0))
        }
        store.apply(TranscriptUpdate(speaker: .me, text: "still talk", isFinal: false, audioStart: 20, audioEnd: 21, receivedAt: 0))
        let ids = Set(store.lines.filter { $0.text == "two" || $0.text == "still talk" }.map(\.id))
        let removed = store.removeLines(ids: ids)
        expect(removed.map(\.line.text) == ["two"], "an unsettled line can't be deleted")
        expect(store.lines.map(\.text) == ["one", "three", "still talk"])
        store.restore(removed)
        expect(store.lines.map(\.text) == ["one", "two", "three", "still talk"])
    },
    // Security audit, 11 Dec: the words lived on in answer subjects, notes and Undo trim.

    TestCase(suite, "an answer about a deleted line loses its subject, and Undo puts it back") {
        var r = record(sample)
        let about = AnswerRecord(id: UUID(), kind: .explain, subject: "Call: the salary numbers are", question: nil, askedAt: 3,
                                 markdown: "They're in the HR sheet.", error: nil, seconds: 2, createdAt: Date(timeIntervalSince1970: 9))
        let other = AnswerRecord(id: UUID(), kind: .check, subject: "Call: fine, moving on", question: nil, askedAt: 10,
                                 markdown: nil, error: nil, seconds: nil, createdAt: Date(timeIntervalSince1970: 12))
        r.answers = [about, other]
        expect(about.subject == AnswerRecord.quoting(.others, "the salary numbers are"), "the format questions use")
        guard let deleted = r.deleteLines([1]) else { return expect(false, "nothing deleted") }
        expect(r.answers.map(\.subject) == [AnswerRecord.deletedSubject, "Call: fine, moving on"], "\(r.answers.map(\.subject))")
        expect(!MeetingExport.markdown(r).contains("salary"), "gone from transcript.md")
        expect(r.answers[0].markdown == "They're in the HR sheet.", "the answer's own text is kept")
        r.undoDelete(deleted)
        expect(r.answers.map(\.subject) == ["Call: the salary numbers are", "Call: fine, moving on"])
    },

    TestCase(suite, "notes written after a deleted line are taken away, and Undo puts them back") {
        var r = record(sample)
        let notes = MeetingNotes(markdown: "**Summary**\nSalary numbers came up.", error: nil, createdAt: Date(timeIntervalSince1970: 60),
                                 basis: "x", automatic: true)
        r.notes = notes
        guard let deleted = r.deleteLines([1]) else { return expect(false, "nothing deleted") }
        expect(r.notes?.markdown == nil && r.notes?.removed == true && r.notes?.automatic == true)
        expect(!MeetingExport.markdown(r).contains("Salary"), "gone from transcript.md")
        expect(NotesBuilder.document(r.notes!, title: "t") == nil, "no notes.md")
        r.undoDelete(deleted)
        expect(r.notes == notes)
    },

    TestCase(suite, "notes written before a line was said are kept when it's deleted") {
        var r = record(sample)
        r.notes = MeetingNotes(markdown: "Early notes", error: nil, createdAt: Date(timeIntervalSince1970: 5), basis: "x", automatic: false)
        _ = r.deleteLines([3])   // said at 10 s, after the notes
        expect(r.notes?.markdown == "Early notes")
    },

    TestCase(suite, "Undo trim keeps out the lines deleted since the trim") {
        var original = record([line(.others, 100, "before"), line(.others, 300, "the salary numbers are"), line(.me, 310, "let's not")])
        original.duration = 400
        let before = AnswerRecord(id: UUID(), kind: .explain, subject: "Call: the salary numbers are", question: nil, askedAt: 300,
                                  markdown: "x", error: nil, seconds: 1, createdAt: Date(timeIntervalSince1970: 1))
        original.answers = [before]
        guard var trimmed = MeetingTrim.trimmed(original, from: 250, to: 400) else { return expect(false, "trim kept nothing") }
        guard let i = trimmed.lines.firstIndex(where: { $0.text.contains("salary") }) else { return expect(false, "line missing") }
        _ = trimmed.deleteLines([i])
        let back = MeetingTrim.restored(original, current: trimmed)
        expect(back.lines.map(\.text) == ["before", "let's not"], "\(back.lines.map(\.text))")
        expect(back.answers.first?.subject == AnswerRecord.deletedSubject)
        var rebuilt = original.lines
        TranscriptRemoval.apply(back.removals ?? [], to: &rebuilt)
        expect(rebuilt.map(\.text) == ["before", "let's not"], "a rebuild leaves it out too")
        expect(MeetingTrim.restored(back, current: trimmed) == back, "applying it twice changes nothing")
    },
]
