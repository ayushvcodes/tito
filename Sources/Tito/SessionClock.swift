import AVFoundation
import Darwin

/// One clock for the whole session: seconds since Start was pressed.
///
/// Audio buffers carry a host time (mach ticks). Converting those and "now" through
/// the same clock is what makes `receivedAt - audioEnd` a real delay.
struct SessionClock: Sendable {
    let startHostTime: UInt64

    init() {
        startHostTime = mach_absolute_time()
    }

    func seconds(hostTime: UInt64) -> Double {
        AVAudioTime.seconds(forHostTime: hostTime) - AVAudioTime.seconds(forHostTime: startHostTime)
    }

    func now() -> Double {
        seconds(hostTime: mach_absolute_time())
    }
}
