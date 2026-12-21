import AVFoundation
import TitoCore

/// Each meeting's folder in ~/Documents/Tito (see MeetingFolders): its transcript, and its audio,
/// one file per stream (room.m4a, call.m4a) plus a small file saying where each starts on the
/// meeting's clock. Until 8 Dec audio lived in Documents/Audio/<meeting id>/ inside Tito's
/// container, where no other program could read it; MeetingLibrary moves it out once.
///
/// Why keep audio: on 26 Nov a whole stretch of a meeting (one speaker's list of rules) never
/// reached the transcript, and without the audio it was gone for good. With it, a meeting can be
/// transcribed again later, by a better engine or with better names (`Tito --compare`).
final class MeetingAudioFolder: @unchecked Sendable {
    let root: URL
    private let lock = NSLock()
    /// Meeting id to its folder, read from each folder's meeting.json.
    private var known: [UUID: URL] = [:]
    private var scanned = false

    init(root: URL) { self.root = root }

    /// ~/Documents/Tito, in your real home: inside the sandbox NSHomeDirectory() is the container.
    static func standard() -> MeetingAudioFolder? {
        MeetingAudioFolder(root: URL(fileURLWithPath: BridgeFiles.realHome + "/Documents/Tito", isDirectory: true))
    }

    /// The meeting's folder if it has one.
    func existing(_ meeting: UUID) -> URL? {
        lock.lock(); defer { lock.unlock() }
        if let url = known[meeting], FileManager.default.fileExists(atPath: url.path) { return url }
        scan()
        return known[meeting]
    }

    private func scan() {
        known = [:]
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(MeetingFolders.infoFile)),
                  let info = MeetingFolders.decode(data) else { continue }
            known[info.id] = folder
        }
        scanned = true
    }

    /// The meeting's folder, made the first time: named by when it started, with meeting.json.
    @discardableResult
    func prepare(_ meeting: UUID, title: String, startedAt: Date, duration: Double = 0) -> URL? {
        if let url = existing(meeting) { return url }
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        let taken = Set((try? fm.contentsOfDirectory(atPath: root.path)) ?? [])
        let folder = root.appendingPathComponent(MeetingFolders.name(startedAt: startedAt, taken: taken), isDirectory: true)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let info = MeetingFolders.Info(id: meeting, title: title, startedAt: startedAt, duration: duration)
            try MeetingFolders.encode(info).write(to: folder.appendingPathComponent(MeetingFolders.infoFile), options: .atomic)
        } catch {
            return nil
        }
        known[meeting] = folder
        return folder
    }

    /// Where the meeting's files go. A meeting with no folder yet gets a path that doesn't exist,
    /// so nothing reads as there; recording and saving call `prepare` first.
    func folder(_ meeting: UUID) -> URL {
        existing(meeting) ?? root.appendingPathComponent(".none-" + meeting.uuidString, isDirectory: true)
    }

    func file(_ meeting: UUID, _ speaker: Speaker) -> URL {
        folder(meeting).appendingPathComponent(speaker == .me ? "room.m4a" : "call.m4a")
    }

    func hasAudio(_ meeting: UUID) -> Bool {
        Speaker.allCases.contains { FileManager.default.fileExists(atPath: file(meeting, $0).path) }
    }

    /// The meeting's saved audio in bytes: both streams; 0 without audio.
    func size(_ meeting: UUID) -> Int64 {
        Speaker.allCases.reduce(0) { total, speaker in
            let bytes = (try? FileManager.default.attributesOfItem(atPath: file(meeting, speaker).path)[.size] as? NSNumber)?.int64Value
            return total + (bytes ?? 0)
        }
    }

    /// Every meeting with a folder.
    func meetings() -> [UUID] {
        lock.lock(); defer { lock.unlock() }
        scan()
        return Array(known.keys)
    }

    /// All saved audio: bytes, and how many meetings have some.
    func total() -> (bytes: Int64, meetings: Int) {
        let sizes = meetings().map(size).filter { $0 > 0 }
        return (sizes.reduce(0, +), sizes.count)
    }

    /// Removes the meeting's whole folder: transcript, audio and all.
    func delete(_ meeting: UUID) {
        guard let url = existing(meeting) else { return }
        try? FileManager.default.removeItem(at: url)
        lock.lock(); known[meeting] = nil; lock.unlock()
    }

    /// Removes only the meeting's audio (see MeetingFolders.isAudio); the transcript stays.
    func deleteAudio(_ meeting: UUID) {
        guard let url = existing(meeting) else { return }
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: url.path)) ?? [] where MeetingFolders.isAudio(name) {
            try? fm.removeItem(at: url.appendingPathComponent(name))
        }
    }

    /// Deletes audio older than the setting allows (see AudioRetention), except `keep`. Only the
    /// audio: the meeting's transcript stays in its folder.
    func applyRetention(days: Int, keep: UUID? = nil) {
        var recorded: [String: Date] = [:]
        for id in meetings() where id != keep && hasAudio(id) {
            let audio = Speaker.allCases.map { file(id, $0) }.first { FileManager.default.fileExists(atPath: $0.path) }
            recorded[id.uuidString] = audio.flatMap { (try? $0.resourceValues(forKeys: [.creationDateKey]))?.creationDate } ?? .distantPast
        }
        for name in AudioRetention.expired(recorded, days: days, now: Date()) {
            if let id = UUID(uuidString: name) { deleteAudio(id) }
        }
    }
}

/// Writes one stream of a meeting to an AAC file, off the capture thread.
/// AAC at about 64 kb/s: speech recognition on compressed audio at that rate matched the
/// original in Google's tests (research, 26 Nov); an hour is about 30 MB per stream.
final class MeetingAudioRecorder: @unchecked Sendable {
    private let url: URL
    private let startURL: URL
    private let queue = DispatchQueue(label: "tito.audio-writer", qos: .utility)
    private var file: AVAudioFile?
    private var failed = false

    init(folder: MeetingAudioFolder, meeting: UUID, speaker: Speaker) {
        url = folder.file(meeting, speaker)
        startURL = url.deletingPathExtension().appendingPathExtension("json")
    }

    /// Called on the capture thread with a buffer this recorder may keep.
    func append(_ buffer: AVAudioPCMBuffer, at seconds: Double) {
        queue.async { [self] in
            guard !failed else { return }
            do {
                if file == nil { try open(format: buffer.format, start: seconds) }
                try file?.write(from: buffer)
            } catch {
                failed = true
                AudioLog.note("Stopped saving audio to \(url.lastPathComponent): \(error)")
            }
        }
    }

    /// Finishes the file. Waits for queued writes.
    func finish() {
        queue.sync {
            file?.close()
            file = nil
        }
    }

    private func open(format: AVAudioFormat, start: Double) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
        file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        // Where this stream starts on the meeting's clock, so transcripts line up with it.
        let start = ["startSeconds": start]
        try JSONSerialization.data(withJSONObject: start).write(to: startURL)
    }
}
