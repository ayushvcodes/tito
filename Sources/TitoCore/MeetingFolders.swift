import Foundation

/// Each meeting as a folder of plain files in ~/Documents/Tito (8 Dec), so other programs, your
/// own Claude sessions included, can read it. Before, transcripts were rows in a database and
/// audio sat in Tito's container, which macOS keeps every other program out of.
///
///     ~/Documents/Tito/2026-12-08 14.05/
///         transcript.md   the transcript and its answers (MeetingExport.markdown)
///         meeting.json    id, title, start and length, so Tito finds the folder again
///         notes.md        the meeting's notes, once written (MeetingNotes)
///         room.m4a        your microphone        (kept 30 days by default)
///         call.m4a        what the Mac played
///
/// Folders are named by when the meeting started, never by its title, so renaming a meeting
/// never moves anything another program may be reading.
public enum MeetingFolders {
    public static let infoFile = "meeting.json"
    public static let transcriptFile = "transcript.md"
    /// The meeting's notes (MeetingNotes), once written.
    public static let notesFile = "notes.md"

    public struct Info: Codable, Equatable, Sendable {
        public let id: UUID
        public var title: String
        public var startedAt: Date
        public var duration: Double

        public init(id: UUID, title: String, startedAt: Date, duration: Double) {
            self.id = id
            self.title = title
            self.startedAt = startedAt
            self.duration = duration
        }
    }

    /// "2026-12-08 14.05", or "2026-12-08 14.05 (2)" when another meeting started that minute.
    public static func name(startedAt: Date, taken: Set<String>, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd HH.mm"
        let base = f.string(from: startedAt)
        guard taken.contains(base) else { return base }
        var n = 2
        while taken.contains("\(base) (\(n))") { n += 1 }
        return "\(base) (\(n))"
    }

    /// Whether a file in a meeting folder is audio, which the "Keep meeting audio" setting
    /// removes: the two streams, where each starts, and originals a trim kept. The transcript,
    /// meeting.json and transcripts saved before a re-transcription stay.
    public static func isAudio(_ name: String) -> Bool {
        ["room.m4a", "call.m4a", "room.json", "call.json"].contains(name) || name.hasPrefix("original-")
    }

    public static func encode(_ info: Info) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(info)
    }

    public static func decode(_ data: Data) -> Info? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Info.self, from: data)
    }
}
