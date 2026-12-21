import Foundation
@testable import TitoCore

private let suite = "SessionReport"

private func sampleStore() -> TranscriptStore {
    var store = TranscriptStore()
    store.apply(TranscriptUpdate(speaker: .others, text: "Any blockers?", isFinal: true, audioStart: 3, audioEnd: 4, receivedAt: 5))
    store.apply(TranscriptUpdate(speaker: .me, text: "The gateway is live on dev.", isFinal: true, audioStart: 65, audioEnd: 67, receivedAt: 68))
    store.apply(TranscriptUpdate(speaker: .me, text: "and the", isFinal: false, audioStart: 68, audioEnd: 69, receivedAt: 69.5))
    return store
}

private func meterWithOneFinal() -> LatencyMeter {
    var meter = LatencyMeter()
    meter.record(TranscriptUpdate(speaker: .me, text: "x", isFinal: true, audioStart: 0, audioEnd: 1, receivedAt: 1.4123))
    return meter
}

let sessionReportTests: [TestCase] = [
    TestCase(suite, "the report lists finished lines with a timestamp and speaker, and leaves out unfinished text") {
        let md = SessionReport.markdown(
            store: sampleStore(), meter: meterWithOneFinal(),
            startedAt: Date(timeIntervalSince1970: 0), duration: 125
        )
        expect(md.contains("`00:03` **Call:** Any blockers?"))
        expect(md.contains("`01:05` **Room:** The gateway is live on dev."))
        expect(!md.contains("and the"))
    },

    TestCase(suite, "consecutive sentences by one speaker are one paragraph, stamped with when it started") {
        var store = TranscriptStore()
        store.apply(TranscriptUpdate(speaker: .others, text: "Any blockers?", isFinal: true, audioStart: 3, audioEnd: 4, receivedAt: 5))
        store.apply(TranscriptUpdate(speaker: .others, text: "Anyone?", isFinal: true, audioStart: 4, audioEnd: 5, receivedAt: 6))
        let md = SessionReport.markdown(
            store: store, meter: LatencyMeter(),
            startedAt: Date(timeIntervalSince1970: 0), duration: 10
        )
        expect(md.contains("`00:03` **Call:** Any blockers? Anyone?"), md)
    },

    TestCase(suite, "latencies are printed in milliseconds, not rounded to whole seconds") {
        let md = SessionReport.markdown(
            store: TranscriptStore(), meter: meterWithOneFinal(),
            startedAt: Date(timeIntervalSince1970: 0), duration: 10
        )
        expect(md.contains("412 ms"), md)
        expect(md.contains("| Final text | Room | 1 |"), md)
    },

    TestCase(suite, "the file name is the local start time, sortable and free of colons and spaces") {
        var parts = DateComponents()
        (parts.year, parts.month, parts.day, parts.hour, parts.minute) = (2026, 11, 25, 9, 5)
        let date = Calendar.current.date(from: parts)!
        expect(SessionReport.fileName(startedAt: date) == "2026-11-25-0905.md", SessionReport.fileName(startedAt: date))
    },

    TestCase(suite, "the duration is shown as minutes and seconds") {
        let md = SessionReport.markdown(
            store: TranscriptStore(), meter: LatencyMeter(),
            startedAt: Date(timeIntervalSince1970: 0), duration: 125
        )
        expect(md.contains("Duration: 2 min 5 s"))
    },
]
