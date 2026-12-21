import Foundation

/// How the meetings list is ordered (5 Dec: it was always newest first).
public enum MeetingSort: String, CaseIterable, Sendable {
    case newest, oldest, longest, largestAudio, mostQuestions

    public var label: String {
        switch self {
        case .newest: "Newest first"
        case .oldest: "Oldest first"
        case .longest: "Longest"
        case .largestAudio: "Largest audio"
        case .mostQuestions: "Most questions"
        }
    }
}

/// When a meeting happened, for the list's filter.
public enum MeetingPeriod: String, CaseIterable, Sendable {
    case all, today, week, month

    public var label: String {
        switch self {
        case .all: "Any time"
        case .today: "Today"
        case .week: "This week"
        case .month: "This month"
        }
    }
}

/// Which meetings the list shows.
public struct MeetingFilter: Equatable, Sendable {
    public var period: MeetingPeriod = .all
    public var withAudio = false
    public var withQuestions = false

    public init(period: MeetingPeriod = .all, withAudio: Bool = false, withQuestions: Bool = false) {
        self.period = period
        self.withAudio = withAudio
        self.withQuestions = withQuestions
    }

    /// True when anything is filtered out, so the list can say "Nothing matches" and the button
    /// can look switched on.
    public var isActive: Bool { period != .all || withAudio || withQuestions }
}

public enum MeetingListing {
    /// The meetings to show, filtered then sorted. `sizes` is each meeting's saved audio in bytes
    /// (missing or 0: no audio). Ties keep newest first.
    public static func apply(_ meetings: [MeetingSummary], sizes: [UUID: Int64], sort: MeetingSort,
                             filter: MeetingFilter, now: Date, calendar: Calendar = .current) -> [MeetingSummary] {
        let shown = meetings.filter { m in
            if filter.withAudio, (sizes[m.id] ?? 0) == 0 { return false }
            if filter.withQuestions, m.answerCount == 0 { return false }
            switch filter.period {
            case .all: return true
            case .today: return calendar.isDate(m.startedAt, inSameDayAs: now)
            case .week: return calendar.isDate(m.startedAt, equalTo: now, toGranularity: .weekOfYear)
            case .month: return calendar.isDate(m.startedAt, equalTo: now, toGranularity: .month)
            }
        }
        let newestFirst = shown.sorted { $0.startedAt > $1.startedAt }
        func by<T: Comparable>(_ key: (MeetingSummary) -> T) -> [MeetingSummary] {
            // A stable sort over the newest-first order, so ties stay newest first.
            newestFirst.enumerated().sorted { a, b in
                let (ka, kb) = (key(a.element), key(b.element))
                return ka != kb ? ka > kb : a.offset < b.offset
            }.map(\.element)
        }
        switch sort {
        case .newest: return newestFirst
        case .oldest: return newestFirst.reversed()
        case .longest: return by { $0.duration }
        case .largestAudio: return by { sizes[$0.id] ?? 0 }
        case .mostQuestions: return by { $0.answerCount }
        }
    }
}

/// File sizes as people read them: "15.8 MB", "1.2 GB", "820 KB".
public enum ByteText {
    public static func size(_ bytes: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useKB, .useMB, .useGB]
        return f.string(fromByteCount: bytes)
    }
}

/// The meetings list shows 25 meetings a page, with "‹ 1 2 3 ›" under it (7 Dec: 100 at first,
/// which about 60 meetings never reached, so no pages showed). Pages are
/// counted from 0 here and shown from 1.
public enum MeetingPaging {
    public static let pageSize = 25

    /// One place in the page row: a page to jump to, or "…" standing for pages left out.
    public enum Item: Hashable, Sendable {
        case page(Int)
        /// `after` is the page the gap follows, so two gaps in one row stay distinct.
        case gap(after: Int)
    }

    /// At least one page, so an empty list still has a page 0.
    public static func pageCount(_ total: Int) -> Int {
        max(1, (total + pageSize - 1) / pageSize)
    }

    /// The page holding the meeting at `index` in the sorted, filtered list.
    public static func page(of index: Int) -> Int {
        max(0, index) / pageSize
    }

    /// `page` moved back inside 0..<pageCount, for when meetings were deleted under it.
    public static func clamp(_ page: Int, total: Int) -> Int {
        min(max(0, page), pageCount(total) - 1)
    }

    /// The positions page `page` shows, out of `total` meetings.
    public static func range(page: Int, total: Int) -> Range<Int> {
        let start = clamp(page, total: total) * pageSize
        return min(start, total)..<min(start + pageSize, total)
    }

    /// The numbers between the arrows. Seven pages or fewer: all of them. More: the first, the
    /// last, and the current one with its neighbours, with "…" for the rest, so the row fits the
    /// sidebar whatever the count: 1 … 4 5 6 … 25.
    public static func items(current: Int, count: Int) -> [Item] {
        guard count > 7 else { return (0..<count).map(Item.page) }
        let current = min(max(0, current), count - 1)
        // Near either end, show five in a row so the row keeps its width as you page.
        let low = current < 4 ? 0 : (current > count - 5 ? count - 5 : current - 1)
        let high = current < 4 ? 4 : (current > count - 5 ? count - 1 : current + 1)
        var out: [Item] = []
        if low > 0 { out += [.page(0)] + (low > 1 ? [.gap(after: 0)] : []) }
        out += (low...high).map(Item.page)
        if high < count - 1 { out += (high < count - 2 ? [.gap(after: high)] : []) + [.page(count - 1)] }
        return out
    }

    /// "26–50 of 60", for the page row's tooltip.
    public static func rangeText(page: Int, total: Int) -> String {
        let r = range(page: page, total: total)
        return r.isEmpty ? "No meetings" : "\(r.lowerBound + 1)–\(r.upperBound) of \(total)"
    }
}
