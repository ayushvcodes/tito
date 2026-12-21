import AppKit
import Combine
import TitoCore
import Foundation

/// Everything the app holds, wired together once: listening, asking, the helper, saved
/// meetings, settings, global shortcuts and the overlay window.
@MainActor
final class AppModel: ObservableObject {
    let files: BridgeFiles?
    let settings: AppSettings
    let session: SessionController
    let ask: AskController
    let helper: HelperManager
    let library: MeetingLibrary
    /// Explain and Check on saved meetings, after they ended.
    let saved: SavedAskController
    let notes: NotesController
    /// Tito's one window, full size or meeting size.
    let window: WindowController
    private let hotKeys = HotKeys()
    @Published private(set) var refusedShortcuts: Set<ShortcutAction> = []
    /// The Mac's mic and speaker volumes, for the controls beside the meters.
    let volume = SystemVolume()
    /// Reminds you Tito is still listening after a call ends, and can start one when a call begins.
    let calls = CallWatcher()
    private var boostWatchers: Set<AnyCancellable> = []
    /// The app that was in front before ⌥⌘A brought Tito forward to type a question.
    private var returnFocusTo: NSRunningApplication?

    init() {
        let files = try? BridgeFiles.standard()
        self.files = files
        settings = AppSettings(files: files)
        session = SessionController()
        ask = AskController(session: session, files: files)
        helper = HelperManager(files: files)
        library = MeetingLibrary(files: files)
        saved = SavedAskController(files: files, library: library)
        notes = NotesController(files: files, library: library)
        window = WindowController()

        session.extraVocabulary = { [weak ask] in ask?.vocabulary ?? [] }
        session.echoCancellation = { [weak settings] in settings?.echoCancellation ?? true }
        // Names typed in Settings first, then the people who write the code, from GitHub.
        session.names = { [weak settings, files] in
            MeetingVocabulary.parse(settings?.names ?? "") + GitHubPeople.names(from: files?.pipeline()?.prs ?? [])
        }
        library.vocabulary = { [weak session] in session?.currentVocabulary() ?? [] }
        ask.hideRepeats = { [weak settings] in !(settings?.showRepeats ?? false) }
        library.hideRepeats = { [weak settings] in !(settings?.showRepeats ?? false) }
        calls.isListening = { [weak session] in session?.state == .listening }
        calls.lastSpeech = { [weak session] in session?.lastSpeechAt ?? Date() }
        calls.autoStart = { [weak settings] in settings?.startOnCall ?? false }
        calls.start = { [weak self] in
            guard let self, !self.session.isRunning else { return }
            self.toggleListening()
        }
        calls.stop = { [weak session] in session?.stop() }
        calls.begin()
        session.futureFixes = { [weak settings] in settings?.futureFixes ?? [] }
        library.futureFixes = { [weak settings] in settings?.futureFixes ?? [] }
        session.rememberFix = { [weak library] fix in library?.rememberFix(fix) }
        library.rememberFix = { [weak settings] fix in
            guard let settings, !settings.futureFixes.contains(fix) else { return }
            settings.futureFixes.append(fix)
        }
        session.audioFolder = { [weak settings, weak library] in
            settings?.audioDays == AudioRetention.never ? nil : library?.audio
        }
        settings.$roomBoost.combineLatest(settings.$callBoost)
            .sink { [weak session] room, call in session?.boosts.set(room: room, call: call) }
            .store(in: &boostWatchers)
        session.onSave = { [weak self] id, startedAt, duration, transcript in
            self?.saveMeeting(id: id, startedAt: startedAt, duration: duration, transcript: transcript)
        }
        ask.unavailableReason = { [weak self] in self?.askUnavailableReason }
        saved.unavailableReason = { [weak self] in self?.answersUnavailableReason }
        notes.unavailableReason = { [weak self] in self?.answersUnavailableReason }
        notes.hideRepeats = { [weak settings] in !(settings?.showRepeats ?? false) }
        // Only the names you typed in Settings, not GitHub's authors: with those, notes turned the
        // meeting's lead, who writes no code, into an author with a name one letter away (10 Dec).
        notes.knownNames = { [weak settings] in MeetingVocabulary.parse(settings?.names ?? "") }
        // Notes by themselves when a meeting ends, after its last save.
        session.onStopped = { [weak self] id in
            guard let self else { return }
            self.notes.meetingEnded(id, enabled: self.settings.writeNotesAtEnd,
                                    provider: Provider(rawValue: self.settings.provider) ?? .claudeSubscription)
        }
        calls.notifications.onOpen = { [weak self] in self?.openFromNotice($0) }
        calls.notifications.onStart = { [weak self] in
            guard let self, !self.session.isRunning else { return }
            self.toggleListening()
        }
        ask.afterTypedQuestion = { [weak self] in self?.returnFocus() }
        // A finished answer updates the saved meeting right away, including answers that land
        // after Stop (before, they stayed "Cut off" in the saved meeting).
        ask.onSettled = { [weak self] in self?.saveNow() }
        // Quitting while listening saves first, instead of losing up to a minute (autosave is per minute).
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveNow() }
        }
        window.attach(model: self)
        library.applyRetention(days: settings.keepDays)
        library.applyAudioRetention(days: settings.audioDays)
        library.audio?.pruneOriginals()   // what a trim kept, after 7 days
        installShortcuts()
        listenOnLaunchIfAsked()
    }

    // MARK: - Listening

    /// `open Tito.app --args --listen-for 30` starts listening at launch and stops after 30 s:
    /// a way to test capture end to end without clicking (used for the 27 Nov audio fix).
    /// Not in release builds (scripts/build.sh --release): any program could start recording
    /// with no click by launching Tito with it (security review, 8 Dec).
    private func listenOnLaunchIfAsked() {
        #if TITO_RELEASE
        return
        #else
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--listen-for"), i + 1 < args.count, let seconds = Double(args[i + 1]) else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            session.start()
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            session.stop()
        }
        #endif
    }

    func toggleListening() {
        if session.state == .listening {
            session.stop()
        } else if !session.isRunning {
            ask.reset()
            calls.reset()
            session.start()
            window.showForStart()
        }
    }

    /// Why Explain, Check and Ask can't run right now, in plain words, or nil when they can.
    var askUnavailableReason: String? {
        if let reason = answersUnavailableReason { return reason }
        if session.transcript.lines.isEmpty {
            return session.state == .listening ? "Nothing has been said yet." : "Start listening, then ask about what was said."
        }
        return nil
    }

    /// Why no question can be answered right now, live or saved: answers off or starting. Nil when they can.
    var answersUnavailableReason: String? {
        guard !helper.isReady else { return nil }
        return helper.summary.tone == .working ? "Answers are starting. Ask again in a few seconds." : "Answers are off. Turn them on to ask."
    }

    /// After a typed question is sent, give the keyboard back to the call (Zoom, Meet).
    private func returnFocus() {
        guard let app = returnFocusTo else { return }
        returnFocusTo = nil
        app.activate()
    }

    /// Saves the current (or just-stopped) meeting now, with its answers so far.
    func saveNow() {
        let id = session.meetingID
        guard !session.transcript.lines.isEmpty || !ask.cards.isEmpty else { return }
        let duration = session.isRunning ? session.elapsed() : (library.load(id)?.duration ?? session.elapsed())
        saveMeeting(id: id, startedAt: session.startedAt, duration: duration, transcript: session.transcript)
    }

    private func saveMeeting(id: UUID, startedAt: Date, duration: Double, transcript: TranscriptStore) {
        let existing = library.load(id)
        var record = MeetingRecord.make(
            id: id, title: existing?.title ?? Self.defaultTitle(startedAt), startedAt: startedAt,
            duration: duration, store: transcript, answers: ask.records, now: Date()
        )
        // Answers asked later from the saved page aren't live cards: keep them, or the next save
        // of the just-stopped meeting (an answer landing late) would drop them.
        let later = existing?.answers.filter { $0.askedLater == true } ?? []
        if let existing { record = MeetingRecord(
            id: id, title: existing.title, startedAt: startedAt, duration: duration, createdAt: existing.createdAt,
            updatedAt: Date(), lines: record.lines, answers: record.answers + later) }
        // Notes asked for during the meeting, or written when it ended, outlive the rebuild.
        record.notes = existing?.notes
        // Rebuilt from the live text every save, so hand fixes are applied again: those made
        // live, and those made in the saved meeting after Stop (an answer landing late saves again).
        var fixes = existing?.fixes ?? []
        fixes += session.fixes.filter { !fixes.contains($0) }
        if !fixes.isEmpty {
            TranscriptFix.apply(fixes, to: &record.lines)
            record.fixes = fixes
        }
        // Lines deleted by hand, live or on the saved page after Stop, stay out of every rebuild.
        var removals = existing?.removals ?? []
        removals += session.removals.filter { !removals.contains($0) }
        if !removals.isEmpty {
            TranscriptRemoval.apply(removals, to: &record.lines)
            record.removals = removals
        }
        library.save(record)
    }

    /// Deletes lines during the meeting, and drops them from the selection.
    /// What the last live deletion took from answer cards and notes, for Undo.
    private var liveForgotten: (deletion: LiveDeletion, subjects: [String: String], notes: MeetingNotes?)?

    /// The words also go from answer cards and notes that quote them (security audit, 11 Dec).
    func deleteLiveLines(_ ids: Set<Int>) {
        guard let deletion = session.deleteLines(ids) else { return }
        ask.selection.subtract(ids)
        let quoted = Set(deletion.lines.map { AnswerRecord.quoting($0.line.speaker, $0.line.text) })
        let subjects = ask.forgetSubjects(quoting: quoted)
        var notes: MeetingNotes?
        if var record = library.load(session.meetingID), let written = record.notes,
           deletion.lines.contains(where: { written.cover(lineAt: $0.line.audioStart, meetingStart: session.startedAt) }) {
            notes = written
            record.notes = written.removedForDeletedLines()
            library.save(record)
        }
        liveForgotten = (deletion, subjects, notes)
        saveNow()
    }

    /// Undo of the last live deletion. The saved meeting forgets the removals first, or the save
    /// that follows would leave the lines out again.
    func undoLiveDelete() {
        guard let deleted = session.lastDeletion else { return }
        library.forget(removals: deleted.removals, of: session.meetingID)
        if let forgotten = liveForgotten, forgotten.deletion == deleted {
            ask.restoreSubjects(forgotten.subjects)
            if let written = forgotten.notes, var record = library.load(session.meetingID), record.notes?.removed == true {
                record.notes = written
                library.save(record)
            }
            liveForgotten = nil
        }
        session.undoDelete(deleted)
    }

    static func defaultTitle(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE h:mm a"
        return "Meeting, \(f.string(from: date))"
    }

    // MARK: - Shortcuts

    func installShortcuts() {
        hotKeys.install(settings.shortcuts) { [weak self] action in self?.perform(action) }
        refusedShortcuts = hotKeys.refused
    }

    func perform(_ action: ShortcutAction) {
        let quick = settings.quickWindow
        switch action {
        case .toggleListening: toggleListening()
        case .toggleOverlay: window.toggle()
        case .explainRecent: quickAsk(.explain)
        case .checkRecent: quickAsk(.check)
        case .askRecent:
            let front = NSWorkspace.shared.frontmostApplication
            returnFocusTo = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
            ask.selectLast(quick)
            window.showMeeting(activate: true)
            window.setExpanded(true)
            ask.requestQuestionFocus()
        case .moveUp: ask.moveCursor(by: -1, extend: false)
        case .moveDown: ask.moveCursor(by: 1, extend: false)
        case .extendUp: ask.moveCursor(by: -1, extend: true)
        case .extendDown: ask.moveCursor(by: 1, extend: true)
        case .toggleLine: ask.toggleCursorLine()
        case .explainSelection: ask.ask(.explain)
        case .checkSelection: ask.ask(.check)
        case .askSelection: ask.requestQuestionFocus()
        case .clearOrFold: ask.clearOrFold()
        case .copyAnswer: ask.copyNewest()
        case .compactOverlay: window.setExpanded(false)
        case .expandedOverlay: window.setExpanded(true)
        }
    }

    func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: .titoOpenMain, object: nil)
    }
}

extension Notification.Name {
    static let titoOpenMain = Notification.Name("titoOpenMain")
    /// Show a saved meeting in the main window; the object is its UUID.
    static let titoOpenMeeting = Notification.Name("titoOpenMeeting")
}
