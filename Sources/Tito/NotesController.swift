import Foundation
import TitoCore

/// Meeting notes (10 Dec): written from the whole transcript by the agent you chose, through the
/// helper like an answer (a request of kind `notes`, see NotesBuilder). Asked for from the Notes
/// tab of any meeting, and by itself when a meeting ends. While they're written they show on the
/// meeting's Notes tab; when they're done they're saved into the meeting, replacing older ones.
@MainActor
final class NotesController: ObservableObject {
    struct Pending: Equatable {
        let id: UUID
        let basis: String
        let createdAt: Date
        let automatic: Bool
        /// What's written so far, and what the agent is doing, in plain words.
        var markdown: String?
        var activity: String
    }

    /// Notes being written, by meeting.
    @Published private(set) var pending: [UUID: Pending] = [:]
    /// Bumped for a meeting when its notes are saved, so its page loads them.
    @Published private(set) var saved: [UUID: Int] = [:]
    /// Why notes couldn't be asked for, by meeting.
    @Published var problem: [UUID: String] = [:]

    /// Why answers (and so notes) can't run right now, or nil. Wired by the app to the helper.
    var unavailableReason: () -> String? = { nil }
    /// Whether repeats of the call are hidden (Settings › Meetings): they're left out of notes too.
    var hideRepeats: () -> Bool = { true }
    /// Names you typed in Settings › Meetings, for spelling people right in the notes.
    var knownNames: () -> [String] = { [] }

    private let files: BridgeFiles?
    private let library: MeetingLibrary
    private var pollTask: Task<Void, Never>?
    private let giveUpAfter: TimeInterval = 300

    init(files: BridgeFiles?, library: MeetingLibrary) {
        self.files = files
        self.library = library
    }

    func hidden(_ r: MeetingRecord) -> Set<Int> { hideRepeats() ? r.repeatedLineIndices : [] }

    /// Asks for a meeting's notes. Returns why it couldn't, or nil once they're on their way.
    @discardableResult
    func write(meeting id: UUID, automatic: Bool = false) -> String? {
        guard pending[id] == nil else { return nil }
        if let reason = unavailableReason() { problem[id] = reason; return reason }
        guard let files, let record = library.load(id) else { return "This meeting couldn't be opened." }
        let notesID = UUID()
        let now = Date()
        let hidden = hidden(record)
        guard let request = NotesBuilder.request(record, hidden: hidden, id: notesID.uuidString, now: now, names: knownNames()) else {
            return "Nothing has been said yet."
        }
        do {
            try files.submit(request, meeting: id)
        } catch {
            return "Couldn't pass the request on: \(error.localizedDescription)"
        }
        pending[id] = Pending(id: notesID, basis: NotesBuilder.fingerprint(NotesBuilder.lines(record, hidden: hidden)),
                              createdAt: now, automatic: automatic, markdown: nil, activity: "Reading the transcript")
        problem[id] = nil
        poll()
        return nil
    }

    /// When a meeting ends: notes by themselves, if Settings say so and enough was said.
    func meetingEnded(_ id: UUID, enabled: Bool, provider: Provider) {
        guard let record = library.load(id), record.notes == nil || record.notes?.automatic == true,
              NotesBuilder.writesAutomatically(record, hidden: hidden(record), enabled: enabled, provider: provider) else { return }
        write(meeting: id, automatic: true)
    }

    // MARK: - Watching for the notes

    private func poll() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.collect()
                if self.pending.isEmpty { self.pollTask = nil; return }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func collect() {
        guard let files else { return }
        for (meeting, var item) in pending {
            var notes = MeetingNotes(markdown: nil, error: nil, createdAt: item.createdAt, basis: item.basis, automatic: item.automatic)
            if let answer = files.answer(for: item.id.uuidString) {
                switch answer.status {
                case .partial:
                    item.markdown = answer.markdown.flatMap { $0.isEmpty ? nil : $0 }
                    item.activity = answer.activity ?? "Writing"
                    pending[meeting] = item
                    continue
                case .done, .failed:
                    notes.markdown = answer.status == .done ? answer.markdown ?? "" : nil
                    notes.error = answer.status == .failed ? answer.error ?? "No notes came back." : nil
                    notes.seconds = answer.seconds
                    notes.cost = answer.cost
                    notes.costEstimated = (answer.estimated ?? false) ? true : nil
                    finish(notes, in: meeting)
                    continue
                }
            }
            if Date().timeIntervalSince(item.createdAt) > giveUpAfter {
                notes.error = "No notes after 5 minutes. Check that answers are on (menu bar)."
                finish(notes, in: meeting)
            }
        }
    }

    /// Saves the notes into their meeting, read fresh so a fix or rename made meanwhile is kept.
    /// A failure keeps notes written earlier, with the error beside them.
    private func finish(_ notes: MeetingNotes, in meeting: UUID) {
        let requestID = pending[meeting]?.id
        pending[meeting] = nil
        guard var record = library.load(meeting) else {
            // Deleted meanwhile: the notes came after the meeting's files were removed.
            if let requestID { files?.forget(questions: [requestID.uuidString]) }
            return
        }
        if notes.markdown == nil, var kept = record.notes, kept.markdown != nil {
            kept.error = notes.error
            record.notes = kept
        } else {
            record.notes = notes
        }
        record.updatedAt = Date()
        library.save(record)
        saved[meeting, default: 0] += 1
    }
}
