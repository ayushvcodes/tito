import Foundation

/// The two times a day the helper refreshes the repo index and the pull requests (7 Dec), kept
/// as "HH:MM" in the helper's config (bridge/schedule.py reads them).
public enum RefreshTimes {
    public static let defaults = ["09:00", "14:00"]

    /// ["09:00", "14:00"] -> "9:00 AM and 2:00 PM"
    public static func text(_ times: [String]) -> String {
        let shown = times.compactMap { date(from: $0) }.map(clock)
        switch shown.count {
        case 0: return text(defaults)
        case 1: return shown[0]
        default: return shown.dropLast().joined(separator: ", ") + " and " + shown.last!
        }
    }

    /// "14:00" -> today at 2:00 PM (for a time picker); nil if it isn't a time.
    public static func date(from time: String, on day: Date = Date(), calendar: Calendar = .current) -> Date? {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
        return calendar.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: day)
    }

    /// A time picker's date -> "14:00".
    public static func string(from date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mm a"
        return f.string(from: date)
    }
}
