@testable import TitoCore
import Foundation

private func line(_ speaker: Speaker, _ start: Double, _ text: String) -> MeetingLine {
    MeetingLine(speaker: speaker, start: start, end: start + 3, text: text)
}

private func record(_ lines: [MeetingLine]) -> MeetingRecord {
    MeetingRecord(id: UUID(), title: "t", startedAt: Date(timeIntervalSince1970: 0), duration: 60,
                  createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0), lines: lines, answers: [])
}

let transcriptFixTests: [TestCase] = [
    TestCase("TranscriptFix", "whole words only, any case, and applying twice changes nothing") {
        expect(WordFix.replace("Robyn", with: "Robin", in: "robyn and Robynish, Robyn.") == ("Robin and Robynish, Robin.", 2))
        let once = WordFix.replace("pull", with: "pull request", in: "review the pull today").text
        expect(once == "review the pull request today")
        expect(WordFix.replace("pull", with: "pull request", in: once).text == once, "no pull request request")
        expect(WordFix.count("Dana", in: "Alex, and Dana, parking together") == 1)
    },
    TestCase("TranscriptFix", "a click finds the whole word, apostrophes and hyphens included") {
        let text = "I don't know Dana's plan for check-in"
        expect(WordFix.word(at: 3, in: text) == NSRange(location: 2, length: 5))
        expect(WordFix.word(at: 15, in: text) == NSRange(location: 13, length: 6))
        expect(WordFix.word(at: 33, in: text) == NSRange(location: 29, length: 8))
        expect(WordFix.word(at: 1, in: text) == nil, "a space is no word")
    },
    TestCase("TranscriptFix", "an edited line gives what changed, widened to whole words") {
        expect(WordFix.change(from: "We met Robyn today", to: "We met Robin today")! == ("Robyn", "Robin"))
        expect(WordFix.change(from: "Alex, and Dana, parking", to: "Alex, and Dina, working")! == ("Dana, parking", "Dina, working"))
        expect(WordFix.change(from: "same", to: "same") == nil)
    },
    TestCase("TranscriptFix", "fixing one place, or every match, records the fix") {
        var r = record([line(.others, 10, "Robyn has it"), line(.me, 20, "ask Robyn")])
        let fix = r.fix(line: 0, range: NSRange(location: 0, length: 5), to: "Robin", everywhere: false)
        expect(r.lines.map(\.text) == ["Robin has it", "ask Robyn"])
        expect(fix == TranscriptFix(from: "Robyn", to: "Robin", speaker: .others, start: 10, everywhere: false))
        _ = r.fix(line: 1, range: NSRange(location: 4, length: 5), to: "Robin", everywhere: true)
        expect(r.lines.map(\.text) == ["Robin has it", "ask Robin"] && r.fixes?.count == 2)
    },
    TestCase("TranscriptFix", "fixes come back after the transcript is rebuilt, and misses are reported") {
        let fixes = [TranscriptFix(from: "Robyn", to: "Robin", speaker: .others, start: 10, everywhere: false),
                     TranscriptFix(from: "Lukoff", to: "Lucas", speaker: .me, start: 95, everywhere: false),
                     TranscriptFix(from: "Dana", to: "Dina", speaker: .me, start: 0, everywhere: true)]
        // New wording from "Transcribe again": a little earlier, slightly different.
        var lines = [line(.others, 12, "So Robyn has the work"), line(.others, 300, "Robyn again, much later"),
                     line(.me, 400, "Dana and Alex")]
        let missed = TranscriptFix.apply(fixes, to: &lines)
        expect(lines.map(\.text) == ["So Robin has the work", "Robyn again, much later", "Dina and Alex"])
        expect(missed.map(\.from) == ["Lukoff"])
        expect(TranscriptFix.apply(fixes, to: &lines).map(\.from) == ["Lukoff"], "a second run changes nothing and only Lukoff misses")
    },
    TestCase("TranscriptFix", "future fixes apply to new text, and a meeting saved before has none") {
        expect(WordFix.applyAll([FutureFix(from: "Robyn", to: "Robin")], to: "Robyn said so") == "Robin said so")
        let old = #"{"id":"\#(UUID().uuidString)","title":"t","startedAt":0,"duration":1,"createdAt":0,"updatedAt":0,"lines":[],"answers":[]}"#
        expect(try JSONDecoder().decode(MeetingRecord.self, from: Data(old.utf8)).fixes == nil)
    },
    TestCase("TranscriptFix", "a live fix changes settled lines only") {
        var store = TranscriptStore()
        store.apply(TranscriptUpdate(speaker: .others, text: "Robyn is here", isFinal: true, audioStart: 0, audioEnd: 1, receivedAt: 0))
        store.apply(TranscriptUpdate(speaker: .others, text: "Robyn again", isFinal: false, audioStart: 2, audioEnd: 3, receivedAt: 0))
        store.replaceEverywhere("Robyn", with: "Robin")
        expect(store.lines.map(\.text) == ["Robin is here", "Robyn again"])
        store.setText("Robin is there", ofLine: store.lines[0].id)
        store.setText("changed", ofLine: store.lines[1].id)
        expect(store.lines.map(\.text) == ["Robin is there", "Robyn again"])
    },
]
