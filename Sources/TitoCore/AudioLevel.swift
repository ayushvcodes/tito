import Foundation

/// How loud a stream is, in dBFS (0 = the loudest a sample can be). Shown as a meter
/// per stream so you can see at a glance whether "Others" is getting any sound.
public enum AudioLevel {
    /// Treated as silence. Below this, the meter shows nothing.
    public static let floor: Double = -80
    /// Quiet speech in a meeting sits well above this; room noise sits below.
    public static let speechThreshold: Double = -55

    /// RMS level of the samples, in dBFS, never below `floor`.
    public static func dbfs<C: Collection>(_ samples: C) -> Double where C.Element == Float {
        guard !samples.isEmpty else { return floor }
        var sum: Double = 0
        for s in samples { sum += Double(s) * Double(s) }
        let rms = (sum / Double(samples.count)).squareRoot()
        guard rms > 0 else { return floor }
        return Swift.max(20 * log10(rms), floor)
    }

    public static func isSound(_ dbfs: Double) -> Bool {
        dbfs > speechThreshold
    }
}
