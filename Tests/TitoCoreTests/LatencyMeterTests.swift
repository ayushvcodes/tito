@testable import TitoCore

private let suite = "LatencyMeter"

private func result(_ speaker: Speaker = .me, final: Bool, end: Double, received: Double) -> TranscriptUpdate {
    TranscriptUpdate(speaker: speaker, text: "x", isFinal: final, audioStart: 0, audioEnd: end, receivedAt: received)
}

let latencyMeterTests: [TestCase] = [
    TestCase(suite, "latency is the time between the audio ending and the text arriving") {
        var meter = LatencyMeter()
        meter.record(result(final: false, end: 2.0, received: 2.35))
        let stats = meter.stats(for: .volatile)
        expect(stats.count == 1)
        expect(approx(stats.p50, 0.35))
    },

    TestCase(suite, "volatile and final results are measured separately") {
        var meter = LatencyMeter()
        meter.record(result(final: false, end: 1, received: 1.2))
        meter.record(result(final: true, end: 1, received: 2.5))
        expect(meter.stats(for: .volatile).count == 1)
        expect(meter.stats(for: .final).count == 1)
        expect(approx(meter.stats(for: .final).p50, 1.5))
    },

    TestCase(suite, "p50, p95 and max use the nearest-rank method") {
        var meter = LatencyMeter()
        // Delays of 0.1 s to 2.0 s in 0.1 s steps: 20 samples.
        for i in 1...20 {
            meter.record(result(.others, final: true, end: 10, received: 10 + Double(i) / 10))
        }
        let s = meter.stats(for: .final)
        expect(s.count == 20)
        expect(approx(s.p50, 1.0), "p50 \(s.p50)")   // rank ceil(0.50 * 20) = 10
        expect(approx(s.p95, 1.9), "p95 \(s.p95)")   // rank ceil(0.95 * 20) = 19
        expect(approx(s.max, 2.0))
    },

    TestCase(suite, "no samples gives zero counts, not a crash") {
        let s = LatencyMeter().stats(for: .final)
        expect(s.count == 0)
        expect(s.p50 == 0)
    },

    TestCase(suite, "a negative delay is kept out of the stats and counted as clock skew") {
        var meter = LatencyMeter()
        meter.record(result(final: true, end: 5, received: 4.9))
        expect(meter.stats(for: .final).count == 0)
        expect(meter.skewedSamples == 1)
    },

    TestCase(suite, "stats can be read per speaker") {
        var meter = LatencyMeter()
        meter.record(result(.me, final: true, end: 1, received: 1.5))
        meter.record(result(.others, final: true, end: 1, received: 3.0))
        expect(approx(meter.stats(for: .final, speaker: .me).p50, 0.5))
        expect(approx(meter.stats(for: .final, speaker: .others).p50, 2.0))
    },
]
