@testable import TitoCore

private let suite = "AudioLevel"

let audioLevelTests: [TestCase] = [
    TestCase(suite, "silence sits at the floor, not at minus infinity") {
        expect(AudioLevel.dbfs([Float](repeating: 0, count: 1024)) == AudioLevel.floor)
        expect(AudioLevel.dbfs([]) == AudioLevel.floor)
    },

    TestCase(suite, "a constant 0.1 signal is -20 dBFS") {
        let level = AudioLevel.dbfs([Float](repeating: 0.1, count: 1024))
        expect(approx(level, -20, tolerance: 0.01), "\(level)")
    },

    TestCase(suite, "a full-scale square wave is 0 dBFS") {
        let square = (0..<1024).map { $0 % 2 == 0 ? Float(1) : Float(-1) }
        expect(approx(AudioLevel.dbfs(square), 0, tolerance: 0.01))
    },

    TestCase(suite, "a stream counts as heard once it rises above the speech threshold") {
        expect(AudioLevel.isSound(-35))
        expect(!AudioLevel.isSound(-70))
    },
]
