/// Measures how long words take to appear: from the moment the audio ends to the
/// moment the matching text arrives. Phase 0 exists to get these numbers.
public struct LatencyMeter: Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        /// First, still-changing text. This is what the user sees appear.
        case volatile
        /// Settled text. This is what later stages (lookups, checks) will act on.
        case final

        public var label: String {
            switch self {
            case .volatile: "First text"
            case .final: "Final text"
            }
        }
    }

    public struct Stats: Sendable, Equatable {
        public let count: Int
        /// Seconds.
        public let p50: Double
        public let p95: Double
        public let max: Double

        public static let empty = Stats(count: 0, p50: 0, p95: 0, max: 0)
    }

    private struct Sample: Sendable {
        let kind: Kind
        let speaker: Speaker
        let delay: Double
    }

    private var samples: [Sample] = []
    /// Results that claimed to arrive before their audio ended. That means the two
    /// clocks disagree; these are counted, not averaged in.
    public private(set) var skewedSamples = 0

    public init() {}

    public mutating func record(_ update: TranscriptUpdate) {
        let delay = update.receivedAt - update.audioEnd
        guard delay >= 0 else {
            skewedSamples += 1
            return
        }
        samples.append(Sample(kind: update.isFinal ? .final : .volatile, speaker: update.speaker, delay: delay))
    }

    public func stats(for kind: Kind, speaker: Speaker? = nil) -> Stats {
        let delays = samples
            .filter { $0.kind == kind && (speaker == nil || $0.speaker == speaker) }
            .map(\.delay)
            .sorted()
        guard let last = delays.last else { return .empty }
        return Stats(
            count: delays.count,
            p50: Self.nearestRank(delays, 0.50),
            p95: Self.nearestRank(delays, 0.95),
            max: last
        )
    }

    /// Nearest-rank percentile on sorted values: the value at rank ceil(p * n).
    private static func nearestRank(_ sorted: [Double], _ p: Double) -> Double {
        let rank = Int((p * Double(sorted.count)).rounded(.up))
        return sorted[Swift.max(rank, 1) - 1]
    }
}
