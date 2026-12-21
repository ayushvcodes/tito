import Foundation
@testable import TitoCore

let echoPolicyTests: [TestCase] = [
    TestCase("EchoPolicy", "the Mac's speakers keep echo cancelling: the call would come back through the mic") {
        expect(EchoPolicy.decide(requested: true, input: .builtIn, output: .builtIn, outputIsHeadphones: false).on)
    },
    TestCase("EchoPolicy", "a Bluetooth headset turns it off: it forced call mode and a reconfiguration storm (21 Dec)") {
        let mic = EchoPolicy.decide(requested: true, input: .bluetooth, output: .bluetooth, outputIsHeadphones: false)
        expect(!mic.on && mic.why == "the microphone is a Bluetooth headset", "\(mic)")
        let ears = EchoPolicy.decide(requested: true, input: .builtIn, output: .bluetooth, outputIsHeadphones: false)
        expect(!ears.on && ears.why == "sound goes to Bluetooth headphones", "\(ears)")
    },
    TestCase("EchoPolicy", "wired headphones in the jack: no echo to remove") {
        expect(!EchoPolicy.decide(requested: true, input: .builtIn, output: .builtIn, outputIsHeadphones: true).on)
    },
    TestCase("EchoPolicy", "off in Settings stays off; other devices keep today's behaviour") {
        expect(!EchoPolicy.decide(requested: false, input: .builtIn, output: .builtIn, outputIsHeadphones: false).on)
        expect(EchoPolicy.decide(requested: true, input: .other, output: .other, outputIsHeadphones: false).on)
    },
    TestCase("EchoPolicy", "rebuilds: five in ten seconds, then wait; later ones are allowed again") {
        var limiter = RebuildLimiter()
        expect((0..<5).allSatisfy { limiter.allow(now: 100 + Double($0)) })
        expect(!limiter.allow(now: 105), "the sixth within 10 s waits")
        expect(limiter.allow(now: 111), "once the first ones are over 10 s old")
    },
]
