import Foundation
@testable import TitoCore

private let suite = "RefreshTimes"

let refreshTimesTests: [TestCase] = [
    TestCase(suite, "the default times read as words") {
        expect(RefreshTimes.text(RefreshTimes.defaults) == "9:00 AM and 2:00 PM", RefreshTimes.text(RefreshTimes.defaults))
        expect(RefreshTimes.text(["17:30"]) == "5:30 PM")
        expect(RefreshTimes.text(["nonsense"]) == "9:00 AM and 2:00 PM", "unreadable falls back to the defaults")
    },

    TestCase(suite, "a time picker's date and back") {
        let d = RefreshTimes.date(from: "14:05")
        expect(d != nil && RefreshTimes.string(from: d!) == "14:05")
        expect(RefreshTimes.date(from: "24:00") == nil && RefreshTimes.date(from: "9") == nil)
    },
]
