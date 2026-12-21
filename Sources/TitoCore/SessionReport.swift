import Foundation

/// The Markdown file saved when a session ends: the measured latencies first (Phase 0's
/// deliverable), then the settled transcript.
public enum SessionReport {
    public static func markdown(
        store: TranscriptStore, meter: LatencyMeter,
        startedAt: Date, duration: Double
    ) -> String {
        var out: [String] = []
        out.append("# Tito session, \(timestamp(startedAt))")
        out.append("")
        out.append("Duration: \(durationText(duration))")
        out.append("")
        out.append("## How fast the words appeared")
        out.append("")
        out.append("Time from the end of the spoken words to the text arriving. Measured on this Mac.")
        out.append("")
        out.append("| Kind | Speaker | Samples | p50 | p95 | Max |")
        out.append("| --- | --- | --- | --- | --- | --- |")
        for kind in LatencyMeter.Kind.allCases {
            for speaker in Speaker.allCases {
                let s = meter.stats(for: kind, speaker: speaker)
                guard s.count > 0 else { continue }
                out.append("| \(kind.label) | \(speaker.label) | \(s.count) | \(ms(s.p50)) | \(ms(s.p95)) | \(ms(s.max)) |")
            }
        }
        if meter.skewedSamples > 0 {
            out.append("")
            out.append("\(meter.skewedSamples) results arrived before their audio ended (clock skew) and are left out.")
        }
        out.append("")
        out.append("## Transcript")
        out.append("")
        for turn in store.turns {
            out.append("`\(clock(turn.start))` **\(turn.speaker.label):** \(turn.text)")
            out.append("")
        }
        return out.joined(separator: "\n")
    }

    /// "2026-11-25-0905.md": local start time, sorts by date, safe in any file system.
    public static func fileName(startedAt: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmm"
        return f.string(from: startedAt) + ".md"
    }

    /// Milliseconds as a whole number: the measurement itself is no finer than that.
    static func ms(_ seconds: Double) -> String {
        "\(Int((seconds * 1000).rounded())) ms"
    }

    static func clock(_ seconds: Double) -> String {
        let total = Int(seconds)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    static func durationText(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return "\(total / 60) min \(total % 60) s"
    }

    static func timestamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: date)
    }
}
