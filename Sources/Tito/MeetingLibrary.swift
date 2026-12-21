import AppKit
import TitoCore
import Foundation
import UniformTypeIdentifiers

/// Saved meetings, for the main window: list, search, open, rename, export, delete.
@MainActor
final class MeetingLibrary: ObservableObject {
    enum ExportFormat: String, CaseIterable {
        case markdown = "Markdown", text = "Plain text", pdf = "PDF"
        var ext: String { switch self { case .markdown: "md"; case .text: "txt"; case .pdf: "pdf" } }
        var type: UTType { switch self { case .markdown: UTType(filenameExtension: "md") ?? .plainText; case .text: .plainText; case .pdf: .pdf } }
    }

    @Published private(set) var meetings: [MeetingSummary] = []
    /// Searches 200 ms after the last keystroke, so typing "pricing" searches once, not seven times.
    @Published var query = "" { didSet { searchSoon() } }
    /// How the list is ordered, kept between launches; and what it shows (see MeetingListing).
    @Published var sort = MeetingSort(rawValue: UserDefaults.standard.string(forKey: "meetingSort") ?? "") ?? .newest {
        didSet { UserDefaults.standard.set(sort.rawValue, forKey: "meetingSort"); page = 0; reload() }
    }
    @Published var filter = MeetingFilter() { didSet { page = 0; reload() } }
    /// Which page of `meetings` the sidebar shows (see MeetingPaging). `meetings` keeps them all,
    /// so a meeting on another page can still be found and revealed.
    @Published var page = 0
    /// Each listed meeting's saved audio in bytes, for its row.
    @Published private(set) var audioSizes: [UUID: Int64] = [:]
    @Published private(set) var problem: String?
    /// Audio sizes already read. Reading them is two file lookups per meeting, and every reload
    /// read them all: 2,000 lookups a keystroke with 1,000 meetings. A size is forgotten when its
    /// meeting is saved (recording, trimming and undoing a trim all save) or deleted, and all of
    /// them when audio retention runs, which deletes audio without saving.
    private var sizeCache: [UUID: Int64] = [:]
    private var search: Task<Void, Never>?

    private let store: MeetingStore?
    /// The shared folder, so deleting a meeting also removes what its questions left there.
    private let files: BridgeFiles?
    /// Each meeting's saved audio, deleted with the meeting.
    let audio = MeetingAudioFolder.standard()
    /// The words a meeting is transcribed with now; the app wires this to the session's.
    var vocabulary: () -> [String] = { [] }
    /// Fixes kept for future meetings, and how to add one ("Also fix in future meetings").
    var futureFixes: () -> [FutureFix] = { [] }
    var rememberFix: (FutureFix) -> Void = { _ in }
    /// Meetings being transcribed again from their audio.
    @Published private(set) var retranscribing: Set<UUID> = []

    init(files: BridgeFiles?) {
        self.files = files
        do {
            store = try files.map { try MeetingStore(path: $0.meetingsDB.path) }
        } catch {
            store = nil
            problem = "Couldn't open the meetings database: \(error)"
        }
        moveOutOfContainer()
        reload()
    }

    /// Once, from 8 Dec: each meeting's audio moves out of Tito's container into its folder in
    /// ~/Documents/Tito (moved, never copied), and every meeting's folder is written, so other
    /// programs can read them. A file that can't be moved stays where it was and is tried again
    /// at the next launch; nothing is deleted that wasn't moved.
    private func moveOutOfContainer() {
        guard let store, let audio else { return }
        let fm = FileManager.default
        if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            let old = docs.appendingPathComponent("Audio", isDirectory: true)
            for name in (try? fm.contentsOfDirectory(atPath: old.path)) ?? [] {
                guard let id = UUID(uuidString: name) else { continue }
                let from = old.appendingPathComponent(name, isDirectory: true)
                let record = load(id)
                let made = (try? from.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
                guard let to = audio.prepare(id, title: record?.title ?? "Meeting", startedAt: record?.startedAt ?? made,
                                             duration: record?.duration ?? 0) else { continue }
                for item in (try? fm.contentsOfDirectory(atPath: from.path)) ?? [] {
                    let target = to.appendingPathComponent(item)
                    if !fm.fileExists(atPath: target.path) { try? fm.moveItem(at: from.appendingPathComponent(item), to: target) }
                }
                if ((try? fm.contentsOfDirectory(atPath: from.path)) ?? ["x"]).isEmpty { try? fm.removeItem(at: from) }
            }
            if ((try? fm.contentsOfDirectory(atPath: old.path)) ?? ["x"]).isEmpty { try? fm.removeItem(at: old) }
        }
        let key = "meetingFoldersWritten"
        guard !UserDefaults.standard.bool(forKey: key), let all = try? store.list() else { return }
        for meeting in all {
            if let record = load(meeting.id) { writeFolder(record) }
        }
        UserDefaults.standard.set(true, forKey: key)
    }

    /// The meeting's transcript.md and meeting.json in its folder (MeetingFolders), rewritten on
    /// every save so other programs always read the current transcript.
    private func writeFolder(_ record: MeetingRecord) {
        guard let audio, let folder = audio.prepare(record.id, title: record.title, startedAt: record.startedAt,
                                                    duration: record.duration) else { return }
        let shown = hideRepeats() ? record.withoutRepeats : record
        try? Data(MeetingExport.markdown(shown).utf8).write(to: folder.appendingPathComponent(MeetingFolders.transcriptFile), options: .atomic)
        let notesFile = folder.appendingPathComponent(MeetingFolders.notesFile)
        if let notes = record.notes, let text = NotesBuilder.document(notes, title: record.title) {
            try? Data(text.utf8).write(to: notesFile, options: .atomic)
        } else if record.notes?.removed == true {
            try? FileManager.default.removeItem(at: notesFile)   // taken away with a deleted line
        }
        let info = MeetingFolders.Info(id: record.id, title: record.title, startedAt: record.startedAt, duration: record.duration)
        try? MeetingFolders.encode(info).write(to: folder.appendingPathComponent(MeetingFolders.infoFile), options: .atomic)
    }

    func reload() {
        guard let store else { return }
        do {
            let trimmed = query.trimmingCharacters(in: .whitespaces)
            let found = trimmed.isEmpty ? try store.list() : try store.search(trimmed)
            for m in found where sizeCache[m.id] == nil { sizeCache[m.id] = audio?.size(m.id) ?? 0 }
            let sizes = Dictionary(uniqueKeysWithValues: found.map { ($0.id, sizeCache[$0.id] ?? 0) })
            audioSizes = sizes
            meetings = MeetingListing.apply(found, sizes: sizes, sort: sort, filter: filter, now: Date())
            // Saving, renaming or deleting keeps your page, unless it no longer exists.
            let kept = MeetingPaging.clamp(page, total: meetings.count)
            if kept != page { page = kept }
        } catch {
            problem = "\(error)"
        }
    }

    private func searchSoon() {
        search?.cancel()
        search = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let self else { return }
            self.page = 0
            self.reload()
        }
    }

    /// The meetings on the current page.
    var shown: ArraySlice<MeetingSummary> {
        meetings[MeetingPaging.range(page: page, total: meetings.count)]
    }

    var pageCount: Int { MeetingPaging.pageCount(meetings.count) }

    /// Turns to the page holding `id`, so selecting it shows its row. False when the search or
    /// filter hides it.
    @discardableResult
    func reveal(_ id: UUID) -> Bool {
        guard let index = meetings.firstIndex(where: { $0.id == id }) else { return false }
        let target = MeetingPaging.page(of: index)
        if target != page { page = target }
        return true
    }

    /// Deletes audio older than `days` (see MeetingAudioFolder.applyRetention), except `keep`.
    func applyAudioRetention(days: Int, keep: UUID? = nil) {
        audio?.applyRetention(days: days, keep: keep)
        sizeCache = [:]
        reload()
    }

    func load(_ id: UUID) -> MeetingRecord? {
        try? store?.load(id)
    }

    func save(_ record: MeetingRecord) {
        do {
            try store?.save(record)
            writeFolder(record)
            sizeCache[record.id] = nil
            reload()
        } catch {
            problem = "Couldn't save the meeting: \(error)"
        }
    }

    /// Fixes words in a saved meeting: one place, or every match with `everywhere`.
    func fix(_ id: UUID, line: Int, range: NSRange, to: String, everywhere: Bool, future: Bool) {
        guard var record = load(id), let fix = record.fix(line: line, range: range, to: to, everywhere: everywhere) else { return }
        record.updatedAt = Date()
        save(record)
        if future { rememberFix(FutureFix(from: fix.from, to: fix.to)) }
    }

    /// Deletes lines from a saved meeting (10 Dec). The deletion is recorded with the meeting, so
    /// "Transcribe again" and a late save leave the lines out too, and the copies "Transcribe
    /// again" kept next to the audio lose them as well. Returns what was taken, for Undo.
    func deleteLines(_ id: UUID, _ indices: Set<Int>) -> DeletedLines? {
        guard var record = load(id), let deleted = record.deleteLines(indices) else { return nil }
        record.updatedAt = Date()
        save(record)
        scrubBackups(of: id, removals: record.removals ?? [])
        scrubOriginals(of: record)
        return deleted
    }

    /// The meetings a trim kept (original-<time>/meeting.json, for Undo trim) lose the deleted
    /// lines too: they sit in the meeting folder, which other programs read (security audit, 11 Dec).
    private func scrubOriginals(of record: MeetingRecord) {
        guard let audio else { return }
        for folder in audio.originals(record.id) {
            let url = folder.appendingPathComponent("meeting.json")
            guard let data = try? Data(contentsOf: url), let original = try? JSONDecoder().decode(MeetingRecord.self, from: data) else { continue }
            let cleaned = MeetingTrim.restored(original, current: record)
            if cleaned != original, let out = try? JSONEncoder().encode(cleaned) { try? out.write(to: url, options: .atomic) }
        }
    }

    /// Undo of `deleteLines`. The copies next to the audio keep the lines out.
    func undoDelete(_ id: UUID, _ deleted: DeletedLines) {
        guard var record = load(id) else { return }
        record.undoDelete(deleted)
        record.updatedAt = Date()
        save(record)
    }

    /// Stops leaving these stretches out (Undo of a deletion made live).
    func forget(removals: [TranscriptRemoval], of id: UUID) {
        guard var record = load(id), let kept = record.removals, kept.contains(where: removals.contains) else { return }
        let left = kept.filter { !removals.contains($0) }
        record.removals = left.isEmpty ? nil : left
        save(record)
    }

    /// The transcripts "Transcribe again" kept (transcript-before-<time>.json), with deleted lines taken out.
    private func scrubBackups(of id: UUID, removals: [TranscriptRemoval]) {
        guard let audio, !removals.isEmpty else { return }
        let folder = audio.folder(id)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix("transcript-before-") && name.hasSuffix(".json") {
            let url = folder.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url), var lines = try? JSONDecoder().decode([MeetingLine].self, from: data) else { continue }
            let before = lines.count
            TranscriptRemoval.apply(removals, to: &lines)
            if lines.count != before, let out = try? JSONEncoder().encode(lines) { try? out.write(to: url, options: .atomic) }
        }
    }

    func rename(_ id: UUID, to title: String) {
        guard var record = load(id), !title.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        record.title = title
        record.updatedAt = Date()
        save(record)
    }

    /// The bridge files of a meeting's questions (see BridgeLeftovers), removed with it.
    private func forgetQuestions(of ids: [UUID]) {
        guard let files else { return }
        for id in ids {
            if let record = load(id) { files.forget(questions: record.answers.map(\.id.uuidString)) }
        }
        files.forget(meetings: Set(ids))
    }

    func delete(_ id: UUID) {
        forgetQuestions(of: [id])
        try? store?.delete(id)
        audio?.delete(id)
        sizeCache[id] = nil
        reload()
    }

    /// Every saved meeting, whatever the search field says.
    var totalCount: Int { (try? store?.count()) ?? 0 }

    /// Deletes every saved meeting except `keep` (the one being recorded), ignoring the search.
    /// Before, this used the search-filtered list, so with a search active it deleted only matches.
    func deleteAll(except keep: UUID?) {
        guard let store, let all = try? store.list() else { return }
        forgetQuestions(of: all.map(\.id).filter { $0 != keep })
        for meeting in all where meeting.id != keep {
            try? store.delete(meeting.id)
            audio?.delete(meeting.id)
        }
        sizeCache = [:]
        reload()
    }

    /// Replaces a meeting's transcript with a new one made from its saved audio, using the names
    /// known now. Answers are kept. The old transcript is kept next to the audio
    /// (transcript-before-<time>.json), so nothing is lost if the new one is worse.
    func retranscribe(_ id: UUID) {
        guard let audio, audio.hasAudio(id), !retranscribing.contains(id), let record = load(id) else { return }
        retranscribing.insert(id)
        problem = nil
        let vocabulary = vocabulary()
        let future = futureFixes()
        Task {
            defer { retranscribing.remove(id) }
            do {
                var lines = try await SavedAudio.lines(meeting: id, folder: audio, vocabulary: vocabulary)
                lines = lines.map { $0.withText(WordFix.applyAll(future, to: $0.text)) }
                // Hand fixes come back where the same words are said near the same time.
                let missed = TranscriptFix.apply(record.fixes ?? [], to: &lines)
                // Lines deleted by hand stay deleted: the audio still has them.
                TranscriptRemoval.apply(record.removals ?? [], to: &lines)
                let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
                let backup = audio.folder(id).appendingPathComponent("transcript-before-\(stamp).json")
                try JSONEncoder().encode(record.lines).write(to: backup)
                var updated = record
                updated.lines = lines
                updated.updatedAt = Date()
                save(updated)
                if !missed.isEmpty {
                    let words = missed.map { "“\($0.from)” → “\($0.to)”" }.joined(separator: ", ")
                    problem = "\(missed.count) of your \(record.fixes?.count ?? 0) fixes didn't find their words in the new transcript, so they weren't applied: \(words). The old transcript is kept next to the audio."
                }
            } catch {
                problem = "Couldn't transcribe the meeting again: \(error.localizedDescription)"
            }
        }
    }

    /// Deletes meetings older than `days` (0 keeps everything).
    func applyRetention(days: Int) {
        guard days > 0, let store, let all = try? store.list() else { return }
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        forgetQuestions(of: all.filter { $0.startedAt < cutoff }.map(\.id))
        for meeting in all where meeting.startedAt < cutoff {
            try? store.delete(meeting.id)
            audio?.delete(meeting.id)
            sizeCache[meeting.id] = nil
        }
        reload()
    }

    /// Hide Room lines that repeat the call in exports (see Repeats).
    var hideRepeats: () -> Bool = { true }

    func export(_ id: UUID, as format: ExportFormat) {
        guard let loaded = load(id) else { return }
        let record = hideRepeats() ? loaded.withoutRepeats : loaded
        let panel = NSSavePanel()
        panel.nameFieldStringValue = MeetingExport.fileName(record, ext: format.ext)
        panel.allowedContentTypes = [format.type]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            switch format {
            case .markdown: try MeetingExport.markdown(record).write(to: url, atomically: true, encoding: .utf8)
            case .text: try MeetingExport.plainText(record).write(to: url, atomically: true, encoding: .utf8)
            case .pdf: try PDFExport.data(for: record).write(to: url)
            }
        } catch {
            problem = "Couldn't export: \(error.localizedDescription)"
        }
    }
}
