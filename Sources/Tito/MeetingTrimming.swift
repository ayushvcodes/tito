import AVFoundation
import Foundation
import TitoCore

/// Trimming a saved meeting, audio included (5 Dec), with the original kept for 7 days so the
/// trim can be undone. The cut itself is decided in TitoCore (MeetingTrim); this moves the files.
///
/// On disk, a trim leaves <meeting folder>/original-<time>/ holding the untrimmed audio, its
/// offsets and the meeting as it was (meeting.json). Undo puts them back.
extension MeetingAudioFolder {
    static let keepOriginalDays = 7

    /// The originals kept by trims of this meeting, newest first.
    func originals(_ meeting: UUID) -> [URL] {
        let folder = folder(meeting)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix("original-") }.sorted(by: >).map { folder.appendingPathComponent($0, isDirectory: true) }
    }

    /// When the newest kept original will be deleted, or nil when there's none.
    func originalKeptUntil(_ meeting: UUID) -> Date? {
        guard let newest = originals(meeting).first,
              let made = (try? newest.resourceValues(forKeys: [.creationDateKey]))?.creationDate else { return nil }
        return made.addingTimeInterval(Double(Self.keepOriginalDays) * 86_400)
    }

    /// Deletes kept originals older than 7 days, in every meeting.
    func pruneOriginals(now: Date = Date()) {
        let fm = FileManager.default
        for id in meetings() {
            for original in originals(id) {
                let made = (try? original.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
                if now.timeIntervalSince(made) > Double(Self.keepOriginalDays) * 86_400 { try? fm.removeItem(at: original) }
            }
        }
    }

    fileprivate func offsetFile(_ audio: URL) -> URL { audio.deletingPathExtension().appendingPathExtension("json") }
}

extension MeetingLibrary {
    /// Keeps only `from`...`to` of the meeting (seconds on its clock), transcript and audio.
    /// Returns nil when done, or what went wrong; on failure nothing is changed.
    func trim(_ id: UUID, from: Double, to: Double) async -> String? {
        guard let record = load(id), let trimmed = MeetingTrim.trimmed(record, from: from, to: to) else {
            return "That stretch has nothing to keep."
        }
        let fm = FileManager.default
        if let audio {
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
            let keep = audio.folder(id).appendingPathComponent("original-\(stamp)", isDirectory: true)
            var moved: [(from: URL, to: URL)] = []
            var written: [URL] = []
            do {
                try fm.createDirectory(at: keep, withIntermediateDirectories: true)
                try JSONEncoder().encode(record).write(to: keep.appendingPathComponent("meeting.json"))
                for speaker in Speaker.allCases {
                    let url = audio.file(id, speaker)
                    guard fm.fileExists(atPath: url.path) else { continue }
                    let offset = SavedAudio.startSeconds(url)
                    let file = try AVAudioFile(forReading: url)
                    let length = Double(file.length) / file.processingFormat.sampleRate
                    let keptAudio = keep.appendingPathComponent(url.lastPathComponent)
                    try fm.moveItem(at: url, to: keptAudio)
                    moved.append((url, keptAudio))
                    let json = audio.offsetFile(url)
                    if fm.fileExists(atPath: json.path) {
                        let keptJSON = keep.appendingPathComponent(json.lastPathComponent)
                        try fm.moveItem(at: json, to: keptJSON)
                        moved.append((json, keptJSON))
                    }
                    // A stream with nothing inside the stretch has no audio left: it stays only in the original.
                    guard let cut = MeetingTrim.streamCut(offset: offset, length: length, from: from, to: to) else { continue }
                    written.append(url)
                    try await Self.cut(keptAudio, to: url, from: cut.fileStart, to: cut.fileEnd)
                    written.append(json)
                    try JSONSerialization.data(withJSONObject: ["startSeconds": cut.newOffset]).write(to: json)
                }
            } catch {
                // Put everything back as it was.
                for url in written { try? fm.removeItem(at: url) }
                for m in moved.reversed() { try? fm.moveItem(at: m.to, to: m.from) }
                try? fm.removeItem(at: keep)
                return "Couldn't trim the audio (\(error.localizedDescription)). Nothing was changed."
            }
        }
        var saved = trimmed
        saved.updatedAt = Date()
        save(saved)
        return nil
    }

    /// Puts back the meeting and audio as they were before the newest trim.
    func undoTrim(_ id: UUID) -> String? {
        let fm = FileManager.default
        guard let audio, let keep = audio.originals(id).first,
              let data = try? Data(contentsOf: keep.appendingPathComponent("meeting.json")),
              var record = try? JSONDecoder().decode(MeetingRecord.self, from: data) else {
            return "The original of this meeting is no longer kept."
        }
        let current = load(id)
        do {
            for speaker in Speaker.allCases {
                let url = audio.file(id, speaker), json = audio.offsetFile(url)
                for (current, kept) in [(url, keep.appendingPathComponent(url.lastPathComponent)),
                                        (json, keep.appendingPathComponent(json.lastPathComponent))] {
                    guard fm.fileExists(atPath: kept.path) else { continue }
                    if fm.fileExists(atPath: current.path) { try fm.removeItem(at: current) }
                    try fm.moveItem(at: kept, to: current)
                }
            }
        } catch {
            return "Couldn't put the original audio back (\(error.localizedDescription))."
        }
        try? fm.removeItem(at: keep)
        // Lines deleted since the trim stay deleted (security audit, 11 Dec).
        if let current { record = MeetingTrim.restored(record, current: current) }
        record.updatedAt = Date()
        save(record)
        return nil
    }

    /// One stretch of an audio file, copied without re-encoding (no loss, and quick).
    private static func cut(_ source: URL, to destination: URL, from start: Double, to end: Double) async throws {
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw CocoaError(.fileWriteUnknown)
        }
        session.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 48_000),
                                        end: CMTime(seconds: end, preferredTimescale: 48_000))
        try await session.export(to: destination, as: .m4a)
    }
}
