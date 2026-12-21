import Foundation

/// What Tito's Claude Code calls have used, as the helper summarises it in Bridge/usage.json.
/// The full log, one line per call, is ~/.tito/usage.jsonl, which the sandboxed app can't read.
public struct UsageSummary: Codable, Sendable, Equatable {
    public struct Period: Codable, Sendable, Equatable {
        /// "Today", "Last 7 days", "Last 30 days" or "All time".
        public let label: String
        /// Questions answered (Explain, Check, Ask).
        public let answers: Int
        /// Calls that kept the repo index current.
        public let refreshes: Int
        /// Calls that ended without a result.
        public let failed: Int
        /// Exact decimal text in dollars, as Claude Code reported it ("0.00118489").
        public let answersCost: String
        public let refreshesCost: String
        public let cost: String
        /// How much of `cost` is estimated (calls Tito stopped before Claude reported a cost),
        /// and how many calls couldn't be priced at all. Absent from helpers before 27 Nov evening.
        public var estimatedCost: String? = nil
        public var unpriced: Int? = nil
    }

    public let periods: [Period]
    /// When counting started (ISO 8601), or nil when nothing has been counted.
    public let since: String?
    /// "list" means public API prices.
    public let costBasis: String?
    public let updatedAt: Double
}

/// Dollar amounts at a precision chosen from the values shown together, so a small figure
/// never reads as $0.00 and every figure in one table has the same number of decimals.
public enum UsageText {
    public static func decimal(_ text: String?) -> Decimal? {
        guard let text else { return nil }
        return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Enough decimals that the smallest non-zero value keeps three significant digits;
    /// at least 2, at most 8.
    public static func decimals(for values: [Decimal]) -> Int {
        guard var x = values.filter({ $0 > 0 }).min() else { return 2 }
        var places = 0
        while x < 100 && places < 8 {
            x *= 10
            places += 1
        }
        return max(2, places)
    }

    /// The values as dollars, all at one precision.
    public static func dollars(_ values: [Decimal]) -> [String] {
        let places = decimals(for: values)
        return values.map { value in
            if value == 0 { return "$0" }
            var source = value
            var rounded = Decimal()
            NSDecimalRound(&rounded, &source, places, .plain)
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.numberStyle = .decimal
            formatter.usesGroupingSeparator = true
            formatter.minimumFractionDigits = places
            formatter.maximumFractionDigits = places
            return "$" + (formatter.string(from: rounded as NSDecimalNumber) ?? "\(rounded)")
        }
    }

    /// One answer's worth, e.g. "worth $0.0412", or "worth at least $0.21 (estimated)" for a
    /// call Tito stopped before Claude reported its cost; nil when there's no figure.
    public static func worth(_ cost: String?, estimated: Bool = false) -> String? {
        guard let value = decimal(cost) else { return nil }
        let amount = dollars([value])[0]
        return estimated ? "worth at least \(amount) (estimated)" : "worth " + amount
    }
}
