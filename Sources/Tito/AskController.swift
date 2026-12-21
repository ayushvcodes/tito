import AppKit
import TitoCore
import Foundation

/// One question and its answer, shown as a card in the overlay.
struct AnswerCard: Identifiable, Equatable {
    enum Status: Equatable {
        case thinking
        /// Being written: the text so far, and what the agent is doing.
        case streaming(markdown: String, activity: String?)
        case done(markdown: String, seconds: Double?)
        case failed(String)
    }

    let id: String
    let kind: AskRequest.Kind
    /// The first line asked about, word for word, until that line is deleted (AnswerRecord.subject).
    var subject: String
    let question: String?
    let started: Date
    /// Seconds into the meeting when it was asked.
    let askedAt: Double
    var status: Status
    var expanded: Bool
    /// What the answer was worth at Claude's prices, exact decimal dollars, once it's done or
    /// failed; `costEstimated` when Tito stopped it before Claude reported a cost.
    var cost: String? = nil
    var costEstimated = false

    /// What it leads with: the verdict and headline, read from the answer so far.
    var summary: AnswerSummary? {
        switch status {
        case .streaming(let md, _) where !md.isEmpty: AnswerSummary.make(markdown: md, kind: kind)
        case .done(let md, _): AnswerSummary.make(markdown: md, kind: kind)
        default: nil
        }
    }

    var isWaiting: Bool {
        switch status {
        case .thinking, .streaming: true
        default: false
        }
    }
}

/// The selection, the keyboard cursor, the questions asked and their answers, and the
/// repo index used for chips and speech vocabulary.
@MainActor
final class AskController: ObservableObject {
    @Published var selection: Set<Int> = []
    @Published private(set) var cursor: Int?
    @Published var question = ""
    @Published private(set) var cards: [AnswerCard] = []
    @Published private(set) var entries: [RepoIndexEntry] = []
    @Published private(set) var matcher = PointerMatcher(entries: [])
    @Published private(set) var pipeline: PipelineSnapshot?
    /// Open PRs, with and without bots, counted once when the pipeline loads.
    @Published private(set) var pipelineOpen: (all: Int, people: Int) = (0, 0)
    private var pipelineDate: Date?
    @Published private(set) var problem: String?
    /// Bumped to move keyboard focus into the question box.
    @Published private(set) var focusRequest = 0

    private let session: SessionController
    private let files: BridgeFiles?
    private var anchor: Int?
    private var indexDate: Date?
    private var pollTask: Task<Void, Never>?
    private let giveUpAfter: TimeInterval = 300
    /// Why a question can't be asked right now (answers off, nothing said yet), or nil.
    /// Wired by the app to the helper and the session.
    var unavailableReason: () -> String? = { nil }
    /// Called after a typed question is sent, so the app can hand focus back to the call.
    var afterTypedQuestion: () -> Void = {}
    /// Called when an answer finishes or fails, so the saved meeting can be updated, also after Stop.
    var onSettled: () -> Void = {}

    init(session: SessionController, files: BridgeFiles?) {
        self.session = session
        self.files = files
        poll()
    }

    var vocabulary: [String] { RepoIndexEntry.vocabulary(entries) }

    // MARK: - Selection and cursor

    /// Click toggles a line; shift-click selects every line from the last click to this one.
    func click(_ id: Int, extend: Bool) {
        let lines = session.transcript.lines
        if extend, let anchor, let from = lines.firstIndex(where: { $0.id == anchor }),
           let to = lines.firstIndex(where: { $0.id == id }) {
            selection.formUnion(lines[min(from, to)...max(from, to)].map(\.id))
        } else if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
        anchor = id
        cursor = id
    }

    func moveCursor(by step: Int, extend: Bool) {
        let lines = session.transcript.lines
        guard !lines.isEmpty else { return }
        let current = cursor.flatMap { id in lines.firstIndex { $0.id == id } } ?? (step < 0 ? lines.count : -1)
        let next = max(0, min(lines.count - 1, current + step))
        cursor = lines[next].id
        if extend { selection.insert(lines[next].id); if current >= 0 && current < lines.count { selection.insert(lines[current].id) } }
    }

    func toggleCursorLine() {
        guard let cursor else { return }
        click(cursor, extend: false)
    }

    func selectLast(_ seconds: Double) {
        selection = session.transcript.ids(inLast: seconds)
    }

    /// Selects just this line and puts the cursor on it, so E or C asks about it.
    func selectOnly(_ id: Int) {
        selection = [id]
        anchor = id
        cursor = id
    }

    func clearSelection() {
        selection = []
        anchor = nil
    }

    /// Esc: clear the selection first; with nothing selected, fold the newest answer.
    func clearOrFold() {
        if !selection.isEmpty { clearSelection(); return }
        if let i = cards.indices.first(where: { cards[$0].expanded }) { cards[i].expanded = false }
    }

    func requestQuestionFocus() {
        focusRequest += 1
    }

    // MARK: - Asking

    /// Asks about the selection, or with nothing selected, the last `window` seconds.
    func ask(_ kind: AskRequest.Kind, about ids: Set<Int>? = nil, window: Double = AskBuilder.defaultWindow) {
        guard let files else { return }
        // The ask bar shows the reason, live, and its buttons are off: nothing waits in a queue.
        if unavailableReason() != nil { return }
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .ask && text.isEmpty { requestQuestionFocus(); return }
        let request = AskBuilder.make(
            kind: kind, question: kind == .ask ? text : nil, store: session.transcript,
            selected: ids ?? selection, id: UUID().uuidString, now: Date(), window: window,
            excluding: hiddenIDs
        )
        guard !request.selected.isEmpty else {
            problem = "Nothing to ask about yet: the transcript is empty."
            return
        }
        do {
            try files.submit(request, meeting: session.meetingID)
            let subject = request.selected.split(separator: "\n").first.map(String.init) ?? ""
            for i in cards.indices { cards[i].expanded = false }
            cards.insert(AnswerCard(id: request.id, kind: kind, subject: subject, question: request.question,
                                    started: Date(), askedAt: session.elapsed(), status: .thinking, expanded: true), at: 0)
            problem = nil
            if ids == nil { clearSelection() }
            if kind == .ask { question = ""; afterTypedQuestion() }
        } catch {
            problem = "Couldn't pass the question on: \(error.localizedDescription)"
        }
    }

    func toggle(_ card: AnswerCard) {
        guard let i = cards.firstIndex(where: { $0.id == card.id }) else { return }
        cards[i].expanded.toggle()
    }

    /// Live line deletion: cards about a deleted line stop quoting it. Returns the old subjects,
    /// by card, for Undo (security audit, 11 Dec).
    func forgetSubjects(quoting quoted: Set<String>) -> [String: String] {
        var old: [String: String] = [:]
        for i in cards.indices where quoted.contains(cards[i].subject) {
            old[cards[i].id] = cards[i].subject
            cards[i].subject = AnswerRecord.deletedSubject
        }
        return old
    }

    func restoreSubjects(_ old: [String: String]) {
        for i in cards.indices where cards[i].subject == AnswerRecord.deletedSubject {
            if let subject = old[cards[i].id] { cards[i].subject = subject }
        }
    }

    func dismiss(_ card: AnswerCard) {
        cards.removeAll { $0.id == card.id }
    }

    func copyNewest() {
        if let card = cards.first(where: { if case .done = $0.status { true } else { false } }) { copy(card) }
    }

    func copy(_ card: AnswerCard) {
        guard case .done(let markdown, _) = card.status else { return }
        // Rich text for Slack and mail, plain text with real bullets for everything else.
        Clipboard.write(html: AnswerClipboard.html(SourceLinks.linkify(markdown, entries: entries), entries: entries),
                        plain: AnswerClipboard.plain(markdown))
    }

    // MARK: - Copying the transcript

    /// How many live transcripts are on screen; ⌘A and ⌘C act on lines only while one is.
    var transcriptsShown = 0

    /// ⌘A: picks every line, as if shift-clicked from the first to the last.
    /// Hide Room lines that repeat the call (see Repeats): from the list, answers and copies.
    var hideRepeats: () -> Bool = { true }
    var hiddenIDs: Set<Int> {
        guard hideRepeats() else { return [] }
        // Worked out again only when the settled lines change (a line settles, or a fix). The
        // transcript changes with every word the engine revises, several times a second, and
        // checking the whole meeting each time made a long call's transcript lag (3 Dec).
        var count = 0, characters = 0, last = -1
        for line in session.transcript.lines where line.isFinal {
            count += 1; characters += line.text.utf8.count; last = line.id
        }
        let key = [count, characters, last]
        if let cached = repeatsCache, cached.key == key { return cached.ids }
        let ids = session.transcript.repeatedIDs
        repeatsCache = (key, ids)
        return ids
    }
    private var repeatsCache: (key: [Int], ids: Set<Int>)?

    func selectAllLines() {
        let hidden = hiddenIDs
        let lines = session.transcript.lines.filter { !hidden.contains($0.id) }
        selection = Set(lines.map(\.id))
        anchor = lines.first?.id
    }

    /// ⌘C: copies the words of the picked lines, a paragraph per turn. False when none are picked.
    func copySelectedLines() -> Bool {
        guard !selection.isEmpty else { return false }
        Clipboard.write(session.transcript.copiedTurns(of: selection.subtracting(hiddenIDs)))
        return true
    }

    /// The Copy transcript button: everything said so far.
    func copyTranscript() {
        let hidden = hiddenIDs
        Clipboard.write(session.transcript.copiedTurns(of: hidden.isEmpty ? nil : Set(session.transcript.lines.map(\.id)).subtracting(hidden)))
    }

    /// Starts a fresh meeting: no answers, no selection.
    func reset() {
        cards = []
        clearSelection()
        cursor = nil
    }

    /// The answers in the form a saved meeting keeps.
    var records: [AnswerRecord] {
        cards.reversed().map { card in
            var markdown: String?, error: String?, seconds: Double?
            switch card.status {
            case .thinking: error = "Still waiting for an answer when the meeting was saved."
            case .streaming(let md, _): markdown = md; error = "Cut off: still being written when the meeting was saved."
            case .done(let md, let s): markdown = md; seconds = s
            case .failed(let message): error = message
            }
            var record = AnswerRecord(id: UUID(uuidString: card.id) ?? UUID(), kind: card.kind, subject: card.subject,
                                      question: card.question, askedAt: card.askedAt, markdown: markdown, error: error,
                                      seconds: seconds, createdAt: card.started)
            record.cost = card.cost
            record.costEstimated = card.costEstimated ? true : nil
            return record
        }
    }

    func refreshRepo(_ name: String?) {
        try? files?.requestRefresh(repo: name)
    }

    func refreshPipeline() {
        try? files?.requestPipelineRefresh()
    }

    // MARK: - Watching the helper's files

    private func poll() {
        pollTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self else { return }
                self.collectAnswers()
                if tick % 20 == 0 { self.reloadIndexIfChanged(); self.reloadPipelineIfChanged() }
                tick += 1
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func collectAnswers() {
        guard let files else { return }
        var settled = false
        defer { if settled { onSettled() } }
        for index in cards.indices where cards[index].isWaiting {
            if let answer = files.answer(for: cards[index].id) {
                switch answer.status {
                case .partial:
                    let next = AnswerCard.Status.streaming(markdown: answer.markdown ?? "", activity: answer.activity)
                    if cards[index].status != next { cards[index].status = next }
                case .done:
                    cards[index].status = .done(markdown: answer.markdown ?? "", seconds: answer.seconds)
                    cards[index].cost = answer.cost
                    cards[index].costEstimated = answer.estimated ?? false
                    announce("\(cards[index].kind.label) answer ready: " + (cards[index].summary?.oneLine ?? ""))
                    settled = true
                case .failed:
                    cards[index].status = .failed(answer.error ?? "No answer came back.")
                    cards[index].cost = answer.cost
                    cards[index].costEstimated = answer.estimated ?? false
                    settled = true
                }
            }
            // Any card still waiting after 5 minutes gives up, including one that got a partial
            // answer and then went quiet (before, those waited forever).
            if cards[index].isWaiting, Date().timeIntervalSince(cards[index].started) > giveUpAfter {
                cards[index].status = cards[index].summary == nil
                    ? .failed("No answer after 5 minutes. Check that answers are on (menu bar).")
                    : .failed("The answer stopped partway and didn't finish within 5 minutes.")
                settled = true
            }
        }
    }

    /// Tells VoiceOver an answer arrived, without moving focus.
    private func announce(_ text: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func reloadPipelineIfChanged() {
        guard let files, let modified = files.pipelineModified(), modified != pipelineDate else { return }
        pipelineDate = modified
        pipeline = files.pipeline()
        pipelineOpen = pipeline.map { ($0.board(repo: nil, includeBots: true).openCount, $0.board(repo: nil, includeBots: false).openCount) } ?? (0, 0)
    }

    private func reloadIndexIfChanged() {
        guard let files, let modified = files.indexModified(), modified != indexDate else { return }
        indexDate = modified
        entries = files.index()
        matcher = PointerMatcher(entries: entries)
    }
}
