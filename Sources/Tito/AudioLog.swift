import AppKit
import CoreAudio
import Foundation

/// Tito's own record of what happened to the audio during a meeting: devices, restarts and
/// their errors, gaps in the audio, and microphone level changes, one timestamped line each.
///
/// Why: on 1 Dec the microphone stopped 1:45 into a call when a headset was removed, and macOS
/// had kept none of Tito's log messages, so there was no way to see what failed. The file is
/// Documents/Logs/audio-<date>.log in Tito's container; every line also goes to NSLog.
enum AudioLog {
    private static let queue = DispatchQueue(label: "tito.audio-log", qos: .utility)
    private static let folder: URL? = (try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                                    appropriateFor: nil, create: true))?
        .appendingPathComponent("Logs", isDirectory: true)

    /// Today's file, e.g. Documents/Logs/audio-2026-12-01.log.
    static var todayFile: URL? {
        folder?.appendingPathComponent("audio-\(stamp("yyyy-MM-dd")).log")
    }

    static func note(_ message: String) {
        NSLog("Tito: %@", message)
        let line = stamp("HH:mm:ss.SSS") + " " + message + "\n"
        queue.async {
            guard let folder, let url = todayFile, let data = line.data(using: .utf8) else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    private static func stamp(_ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f.string(from: Date())
    }

    // MARK: - Device names, for the log

    /// The name of the default input or output device, e.g. "MacBook Pro Microphone", "AirPods Pro".
    static func defaultDeviceName(input: Bool) -> String {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return "none" }
        return name(of: id)
    }

    static func name(of id: AudioObjectID) -> String {
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr, let name else { return "device \(id)" }
        return name.takeRetainedValue() as String
    }

    /// The default input device's volume (0–1), as Control Center shows it; nil when it has none.
    static func inputVolume() -> Float? {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr else { return nil }
        for element in [kAudioObjectPropertyElementMain, 1] {
            var volume = Float32(0)
            var vsize = UInt32(MemoryLayout<Float32>.size)
            var vaddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                                      mScope: kAudioDevicePropertyScopeInput, mElement: element)
            if AudioObjectHasProperty(id, &vaddress), AudioObjectGetPropertyData(id, &vaddress, 0, nil, &vsize, &volume) == noErr {
                return volume
            }
        }
        return nil
    }

    /// The app in front right now, as a hint (not proof) of who changed a setting.
    @MainActor static var frontApp: String {
        NSWorkspace.shared.frontmostApplication?.localizedName ?? "unknown"
    }
}

/// When a capture last delivered audio, readable from another thread.
final class AudioArrivals: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Date?

    func mark() {
        lock.lock()
        last = Date()
        lock.unlock()
    }

    /// Seconds since the last buffer; nil before the first.
    var secondsSinceLast: Double? {
        lock.lock()
        defer { lock.unlock() }
        return last.map { Date().timeIntervalSince($0) }
    }
}
