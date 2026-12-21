import Foundation
import TitoCore

/// Explain and Check on a saved meeting, after it ended (5 Dec). The question goes to the
/// helper like a live one (SavedAsk builds it); while it's written the answer shows on the
/// meeting's page, and when it's done it is saved into the meeting, after the lines it was about.
///
/// Apart from AskController on purpose: that one belongs to the live meeting, and its answers
/// are the live meeting's (it rebuilds them into the saved record at every autosave).
@MainActor
final class SavedAskController: ObservableObject {
    /// The saved meeting on screen, for ⌥⌘E and ⌥⌘K: its selected lines and the player's position.
    struct Front {
        let meetingID: UUID
        var selection: Set<Int> = []
        /// Seconds into the meeting, once its audio has been played; nil before.
        var playhead: () -> Double? = { nil }
        /// Lines left out of view (repeats of the call), left out of questions too.
        var hidden: Set<Int> = []
    }

    struct Pending {
        var answer: AnswerRecord
        /// What the agent is doing, in plain words, for the page.
        var activity: String
    }

    var front: Front?
    /// Answers being written, by meeting.
    @Published private(set) var pending: [UUID: [Pending]] = [:]
    /// Bumped for a meeting when an answer is saved into it, so its page loads it again.
    @Published private(set) var saved: [UUID: Int] = [:]
    /// A problem to show on a meeting's page (couldn't ask, or a notice that couldn't be shown).
    @Published var problem: [UUID: String] = [:]

    /// Why answers can't run right now (off, or starting), or nil. Wired by the app to the helper.
    var unavailableReason: () -> String? = { nil }

    private let files: BridgeFiles?
    private let library: MeetingLibrary
    private var pollTask: Task<Void, Never>?
    private let giveUpAfter: TimeInterval = 300

    init(files: BridgeFiles?, library: MeetingLibrary) {
        self.files = files
        self.library = library
    }

    /// The lines ⌥⌘E / ⌥⌘K would ask about on the meeting in front: its selection, or the
    /// `window` seconds before the player's position. Empty when nothing is picked.
    func frontSubject(window: Double) -> [Int] {
        guard let front, let record = library.load(front.meetingID) else { return [] }
        return SavedAsk.subject(record, selected: front.selection, playhead: front.playhead(), window: window, hidden: front.hidden)
    }

    /// Sends the question. Returns why it couldn't, or nil once it's on its way.
    @discardableResult
    func ask(_ kind: AskRequest.Kind, meeting id: UUID, lines: [Int]) -> String? {
        if let reason = unavailableReason() { return reason }
        guard let files, let record = library.load(id) else { return "This meeting couldn't be opened." }
        let hidden = front?.meetingID == id ? front?.hidden ?? [] : []
        let answerID = UUID()
        let now = Date()
        guard let request = SavedAsk.request(kind: kind, record: record, lines: lines, hidden: hidden,
                                             id: answerID.uuidString, now: now),
              let answer = SavedAsk.record(kind: kind, record: record, lines: lines.filter { !hidden.contains($0) },
                                           id: answerID, now: now) else {
            return "Select the lines you want to ask about first."
        }
        do {
            try files.submit(request, meeting: id)
        } catch {
            return "Couldn't pass the question on: \(error.localizedDescription)"
        }
        pending[id, default: []].append(Pending(answer: answer, activity: "Thinking"))
        problem[id] = nil
        poll()
        return nil
    }

    /// For the page: answers being written, keyed by answer, with what the agent is doing.
    func activity(for meeting: UUID) -> [UUID: String] {
        Dictionary(uniqueKeysWithValues: (pending[meeting] ?? []).map { ($0.answer.id, $0.activity) })
    }

    /// The meeting as its page shows it: the saved answers and those still being written.
    func withPending(_ record: MeetingRecord) -> MeetingRecord {
        guard let waiting = pending[record.id], !waiting.isEmpty else { return record }
        var shown = record
        shown.answers += waiting.map(\.answer).filter { a in !record.answers.contains { $0.id == a.id } }
        return shown
    }

    // MARK: - Watching for answers

    private func poll() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.collect()
                if self.pending.values.allSatisfy(\.isEmpty) { self.pollTask = nil; return }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func collect() {
        guard let files else { return }
        for (meeting, list) in pending {
            var still: [Pending] = []
            for var item in list {
                let id = item.answer.id
                if let answer = files.answer(for: id.uuidString) {
                    switch answer.status {
                    case .partial:
                        item.answer.markdown = answer.markdown.flatMap { $0.isEmpty ? nil : $0 }
                        item.activity = answer.activity ?? "Writing"
                    case .done, .failed:
                        item.answer.markdown = answer.status == .done ? answer.markdown ?? "" : nil
                        item.answer.error = answer.status == .failed ? answer.error ?? "No answer came back." : nil
                        item.answer.seconds = answer.seconds
                        item.answer.cost = answer.cost
                        item.answer.costEstimated = (answer.estimated ?? false) ? true : nil
                        finish(item.answer, in: meeting)
                        continue
                    }
                }
                if Date().timeIntervalSince(item.answer.createdAt) > giveUpAfter {
                    item.answer.error = item.answer.markdown == nil
                        ? "No answer after 5 minutes. Check that answers are on (menu bar)."
                        : "The answer stopped partway and didn't finish within 5 minutes."
                    finish(item.answer, in: meeting)
                    continue
                }
                still.append(item)
            }
            pending[meeting] = still.isEmpty ? nil : still
        }
    }

    /// Saves a finished (or failed) answer into its meeting, read fresh from disk so a fix or
    /// rename made meanwhile is kept.
    private func finish(_ answer: AnswerRecord, in meeting: UUID) {
        guard var record = library.load(meeting) else {
            // Deleted meanwhile: the answer came after the meeting's files were removed.
            files?.forget(questions: [answer.id.uuidString])
            return
        }
        record.answers.removeAll { $0.id == answer.id }
        record.answers.append(answer)
        record.updatedAt = Date()
        library.save(record)
        saved[meeting, default: 0] += 1
    }
}
