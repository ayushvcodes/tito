import AVFoundation
import TitoCore
import Foundation

/// Measures each stream's loudness on the capture threads; the panel reads it ten
/// times a second. This is how you can tell "Others is silent" from "the speech
/// engine isn't hearing words".
final class LevelMonitor: @unchecked Sendable {
    struct Reading {
        var me = AudioLevel.floor
        var others = AudioLevel.floor
        var othersEverHeard = false
    }

    private let lock = NSLock()
    private var reading = Reading()

    func record(_ buffer: AVAudioPCMBuffer, from speaker: Speaker) {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        let level = AudioLevel.dbfs(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        lock.lock()
        defer { lock.unlock() }
        switch speaker {
        case .me:
            reading.me = level
        case .others:
            reading.others = level
            if AudioLevel.isSound(level) { reading.othersEverHeard = true }
        }
    }

    func read() -> Reading {
        lock.lock()
        defer { lock.unlock() }
        return reading
    }

    func reset() {
        lock.lock()
        reading = Reading()
        lock.unlock()
    }
}

/// How much louder each stream is made for Tito alone (not for your Mac or the call): 1 is off,
/// 2 is +6 dB, 4 is +12 dB. Read on the capture threads, set from Settings and the live view.
final class Boosts: @unchecked Sendable {
    private let lock = NSLock()
    private var room: Float = 1
    private var call: Float = 1

    func set(room: Double, call: Double) {
        lock.withLock { self.room = Float(room); self.call = Float(call) }
    }

    func gain(for speaker: Speaker) -> Float {
        lock.withLock { speaker == .me ? room : call }
    }

    /// A louder copy of the buffer, clipped to full scale; the buffer itself when the gain is 1.
    static func apply(_ gain: Float, to buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        guard gain != 1, let source = buffer.floatChannelData,
              let out = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength),
              let dest = out.floatChannelData else { return buffer }
        out.frameLength = buffer.frameLength
        let count = Int(buffer.frameLength)
        let stride = buffer.stride
        for channel in 0..<(buffer.format.isInterleaved ? 1 : Int(buffer.format.channelCount)) {
            for i in 0..<(count * stride) {
                dest[channel][i] = max(-1, min(1, source[channel][i] * gain))
            }
        }
        return out
    }
}
