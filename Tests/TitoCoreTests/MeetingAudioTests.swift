import Foundation
@testable import TitoCore

private let suite = "MeetingAudio"

let meetingAudioTests: [TestCase] = [
    TestCase(suite, "with echo cancellation on, the tap's 2-channel buffer is picked, not the speakers' 6-channel one") {
        // The layout seen on 26 Nov: the MacBook speakers' echo reference, then Tito's tap.
        expect(TapBuffers.pick(channelsPerBuffer: [6, 2], tapChannels: 2) == 1)
    },

    TestCase(suite, "a single buffer is the tap, whatever its channel count") {
        expect(TapBuffers.pick(channelsPerBuffer: [2], tapChannels: 2) == 0)
        expect(TapBuffers.pick(channelsPerBuffer: [1], tapChannels: 2) == 0)
    },

    TestCase(suite, "the last matching buffer wins, and no match gives nil") {
        expect(TapBuffers.pick(channelsPerBuffer: [2, 6, 2], tapChannels: 2) == 2)
        expect(TapBuffers.pick(channelsPerBuffer: [6, 3], tapChannels: 2) == nil)
        expect(TapBuffers.pick(channelsPerBuffer: [], tapChannels: 2) == nil)
    },

    TestCase(suite, "names typed in Settings split on lines, commas and semicolons") {
        let names = MeetingVocabulary.parse("Fabrikam, Priya\nArjun;  Contoso \n\n,")
        expect(names == ["Fabrikam", "Priya", "Arjun", "Contoso"], "\(names)")
    },

    TestCase(suite, "names come before repo terms, duplicates go, and the list stops at the limit") {
        let words = MeetingVocabulary.build(names: ["Fabrikam", "ServiceA"], terms: ["serviceA", "acme-web", "dev"], limit: 3)
        expect(words == ["Fabrikam", "ServiceA", "acme-web"], "\(words)")
        expect(MeetingVocabulary.build(names: [], terms: Array(repeating: "x", count: 5) + (1...200).map { "t\($0)" }).count == 100)
    },

    TestCase(suite, "audio older than the retention goes; forever keeps all; never keeps none") {
        let now = Date(timeIntervalSince1970: 100 * 86_400)
        let recorded = ["old": now.addingTimeInterval(-31 * 86_400), "new": now.addingTimeInterval(-2 * 86_400)]
        expect(AudioRetention.expired(recorded, days: 30, now: now) == ["old"])
        expect(AudioRetention.expired(recorded, days: AudioRetention.forever, now: now).isEmpty)
        expect(AudioRetention.expired(recorded, days: AudioRetention.never, now: now) == ["new", "old"])
    },
]
