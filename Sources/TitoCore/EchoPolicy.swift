import Foundation

/// How a device reaches the Mac, as far as echo cancelling cares.
public enum AudioTransport: Sendable, Equatable { case builtIn, bluetooth, other }

/// Whether the microphone gets Apple's echo cancelling (voice processing), 21 Dec.
///
/// It's there for one case: the call playing on the Mac's own speakers and the microphone
/// hearing it again (26 Nov review). On headphones there's no echo to remove. On a Bluetooth
/// headset it does harm: it switches the headset into its call mode, the audio system reconfigured
/// 517 times in a minute, each one restarting the microphone (the orange dot flickered), and then
/// voice processing failed about 50 times a second (clean-account test, 21 Dec, a Sony headset).
public enum EchoPolicy {
    /// On, or off with why. `outputIsHeadphones`: the Mac's own output is its headphone jack.
    public static func decide(requested: Bool, input: AudioTransport, output: AudioTransport,
                              outputIsHeadphones: Bool) -> (on: Bool, why: String?) {
        guard requested else { return (false, "turned off in Settings") }
        if input == .bluetooth { return (false, "the microphone is a Bluetooth headset") }
        if output == .bluetooth { return (false, "sound goes to Bluetooth headphones") }
        if output == .builtIn && outputIsHeadphones { return (false, "sound goes to wired headphones") }
        return (true, nil)
    }
}

/// Rebuilds of the microphone, counted, so a storm of audio reconfigurations can't restart it
/// hundreds of times: past `limit` in `window` seconds, the next one waits (MicCapture).
public struct RebuildLimiter: Sendable {
    public let limit: Int
    public let window: Double
    private var times: [Double] = []

    public init(limit: Int = 5, window: Double = 10) {
        self.limit = limit
        self.window = window
    }

    /// Records a rebuild at `now`; false when it's one too many for the window.
    public mutating func allow(now: Double) -> Bool {
        times = times.filter { now - $0 < window }
        guard times.count < limit else { return false }
        times.append(now)
        return true
    }
}
