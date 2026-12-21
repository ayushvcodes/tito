import TitoCore
import SwiftUI

/// One saved meeting: what was said on the left, as one selectable text with a marker where
/// each answer was asked, and the answers on the right as cards, like the live page (5 Dec),
/// with Explain and Check for the selected lines. Rename, export and delete in the header.
struct MeetingDetailView: View {
    @ObservedObject var library: MeetingLibrary
    /// Explain and Check on this meeting after it ended; answers being written show here.
    @ObservedObject var saved: SavedAskController
    /// The meeting's notes, in the second tab on the right (10 Dec).
    @ObservedObject var notes: NotesController
    let id: UUID
    let entries: [RepoIndexEntry]
    /// True for the meeting being recorded right now: it can't be deleted (autosave would bring
    /// it back within a minute), and its page doesn't update live (the Now page does).
    var isLive: Bool = false
    /// Hide Room lines that repeat the call (see Repeats); Settings › Meetings can show them.
    var hideRepeats: Bool = true
    let onDeleted: () -> Void
    @State private var record: MeetingRecord?
    @StateObject private var player = MeetingPlayer()
    @State private var title = ""
    @State private var renaming = false
    @State private var confirmDelete = false
    @State private var confirmRetranscribe = false
    @State private var trimming = false
    @State private var trimProblem: String?
    @State private var keptUntil: Date?
    @State private var offerHidden = false
    /// The transcript lines selected on the left.
    @State private var selectedLines: Set<Int> = []
    /// The answer card to open (its marker was clicked) and the answer to show in the transcript.
    @State private var focus: (id: UUID, count: Int)?
    @State private var locate: (id: UUID, count: Int)?
    @State private var clicks = 0
    /// The last lines deleted, for Undo (the banner and ⌘Z).
    @State private var deleted: DeletedLines?
    @State private var sideTab: MeetingSideTab = .answers
    @FocusState private var titleFocused: Bool

    var body: some View {
        Group {
            if let record {
                VStack(alignment: .leading, spacing: 0) {
                    header(record)
                        .padding(.horizontal, Theme.s5)
                        .padding(.vertical, Theme.s4)
                    if let problem = library.problem ?? trimProblem ?? saved.problem[id] {
                        Text(problem).font(Theme.small).foregroundStyle(.orange)
                            .padding(.horizontal, Theme.s5).padding(.bottom, Theme.s3)
                    }
                    trimBanner(record).padding(.horizontal, Theme.s5).padding(.bottom, Theme.s3)
                    if let deleted {
                        DeletedLinesBanner(count: deleted.count, onUndo: {
                            library.undoDelete(id, deleted)
                            self.deleted = nil
                            load()
                        }, onClose: { self.deleted = nil })
                        .padding(.horizontal, Theme.s5).padding(.bottom, Theme.s3)
                    }
                    Divider()
                    HStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: 0) {
                            if !isLive, !record.lines.isEmpty {
                                Text(Self.fixHint)
                                    .font(Theme.small).foregroundStyle(.secondary)
                                    .padding(.horizontal, Theme.s5).padding(.top, Theme.s2)
                            }
                            timeline(record)
                            if player.hasAudio {
                                Divider()
                                PlayerControls(player: player, suggested: MeetingTrim.suggestion(record),
                                               onTrim: isLive ? nil : { runTrim(from: $0, to: $1) }, trimming: trimming)
                            }
                        }
                        .frame(minWidth: 320 * Theme.scale, maxWidth: .infinity)
                        Divider()
                        side(record)
                            .frame(minWidth: 320 * Theme.scale, idealWidth: 400 * Theme.scale, maxWidth: 480 * Theme.scale)
                    }
                }
            } else {
                Text("This meeting couldn't be opened.").foregroundStyle(.secondary)
            }
        }
        .onAppear { load(); registerFront() }
        .onDisappear {
            player.close()
            if saved.front?.meetingID == id { saved.front = nil }
        }
        .onChange(of: isLive) { _, _ in registerFront() }
        // Undo belongs to the meeting it was deleted from.
        .onChange(of: id) { _, _ in deleted = nil }
        // An answer asked here finished and was saved into the meeting.
        // Only the record: reloading the audio too would send the player back to the start.
        .onChange(of: saved.saved[id]) { _, _ in record = library.load(id) }
        // Notes written by themselves when this meeting ended: show them as they come.
        .onChange(of: notes.pending[id]?.automatic) { _, automatic in if automatic == true { sideTab = .notes } }
        .onChange(of: notes.saved[id]) { _, _ in record = library.load(id) }
        // Show the new transcript when "Transcribe again" finishes.
        .onChange(of: library.retranscribing.contains(id)) { _, running in if !running { load() } }
        .confirmationDialog("Transcribe this meeting again?", isPresented: $confirmRetranscribe) {
            Button("Transcribe again") { library.retranscribe(id) }
        } message: {
            Text("Makes a new transcript from the saved audio, with the names Tito knows now (Settings and GitHub). It replaces this one; answers stay, and this transcript is kept as a backup next to the audio. Words you fixed are fixed again where the same words are said near the same time; Tito tells you about any it can't place.")
        }
        .confirmationDialog("Delete this meeting?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                library.delete(id)
                onDeleted()
            }
        } message: {
            Text("Its transcript and answers are removed from this Mac. Exported files are kept.")
        }
    }

    /// Tells ⌥⌘E and ⌥⌘K this meeting is on screen. Not the meeting being recorded: there they
    /// ask about the live meeting.
    private func registerFront() {
        guard !isLive, let record else {
            if saved.front?.meetingID == id { saved.front = nil }
            return
        }
        let player = player
        saved.front = SavedAskController.Front(
            meetingID: id,
            playhead: { player.hasAudio && (player.isPlaying || player.position > 0) ? player.position : nil },
            hidden: hideRepeats ? record.repeatedLineIndices : [])
    }

    /// The right side: Answers and Notes, as two tabs.
    private func side(_ r: MeetingRecord) -> some View {
        VStack(spacing: 0) {
            MeetingSideTabs(tab: $sideTab, answerCount: saved.withPending(r).answers.count)
            Divider()
            if sideTab == .answers {
                answers(r)
            } else {
                NotesPane(notes: notes, library: library, meeting: id, entries: entries)
            }
        }
    }

    private func answers(_ r: MeetingRecord) -> some View {
        SavedAnswersColumn(
            answers: saved.withPending(r).answers, pending: saved.activity(for: id), entries: entries,
            selected: selectedLines.count,
            unavailable: isLive ? "This meeting is being recorded: ask on the Now page." : saved.unavailableReason(),
            focus: focus,
            onAsk: { kind in saved.problem[id] = saved.ask(kind, meeting: id, lines: Array(selectedLines)) },
            onLocate: { answer in clicks += 1; locate = (answer, clicks) })
    }

    private func load() {
        record = library.load(id)
        if let audio = library.audio, audio.hasAudio(id), let record {
            player.load(meeting: id, folder: audio, length: record.duration)
        }
        title = record?.title ?? ""
        keptUntil = library.audio?.originalKeptUntil(id)
    }

    /// The offer to cut long silences, or, after a trim, Undo trim. Never on the meeting being recorded.
    @ViewBuilder private func trimBanner(_ r: MeetingRecord) -> some View {
        if !isLive, let until = keptUntil {
            TrimKept(until: until) {
                player.unload()
                trimProblem = library.undoTrim(id)
                load()
            }
        } else if !isLive, !offerHidden, !TrimOffer.dismissed(id), let s = MeetingTrim.suggestion(r) {
            TrimOffer(record: r, suggestion: s, trimming: trimming, onTrim: { runTrim(from: s.from, to: s.to) },
                      onDismiss: { TrimOffer.dismiss(id); offerHidden = true })
        }
    }

    /// Trims transcript and audio to `from`...`to`. The player lets go of the files first.
    private func runTrim(from: Double, to: Double) {
        trimming = true
        player.unload()
        Task {
            trimProblem = await library.trim(id, from: from, to: to)
            trimming = false
            load()
        }
    }

    private func header(_ r: MeetingRecord) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.s3) {
            VStack(alignment: .leading, spacing: 2) {
                if renaming {
                    // Only editable after Rename, so keys pressed on opening a meeting don't replace its name.
                    TextField("Meeting name", text: $title)
                        .textFieldStyle(.plain)
                        .font(Theme.title)
                        .focused($titleFocused)
                        .onSubmit(commitRename)
                        .onExitCommand { title = r.title; renaming = false }
                        .onAppear { titleFocused = true }
                } else {
                    Text(r.title).font(Theme.title).textSelection(.enabled)
                }
                Text(subtitle(r)).font(Theme.body).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            Button(renaming ? "Done" : "Rename") { renaming ? commitRename() : (renaming = true) }
            if library.audio?.hasAudio(id) == true {
                let running = library.retranscribing.contains(id)
                Button(running ? "Transcribing…" : "Transcribe again") { confirmRetranscribe = true }
                    .disabled(running || isLive)
                    .help(isLive ? "This meeting is being recorded. Stop listening first." : "Make a new transcript from this meeting's saved audio")
            }
            CopyTranscriptButton { Clipboard.write((hideRepeats ? r.withoutRepeats : r).copiedTurns) }
                .disabled(r.turns.isEmpty)
                .help("Copy the whole transcript, just the words, a paragraph per turn. To copy part of it, select it and press ⌘C.")
            Menu("Export") {
                ForEach(MeetingLibrary.ExportFormat.allCases, id: \.self) { format in
                    Button(format.rawValue + "…") { library.export(id, as: format) }
                }
            }
            .fixedSize()
            Button(role: .destructive) { confirmDelete = true } label: {
                Label("Delete", systemImage: "trash").labelStyle(.iconOnly)
            }
            .disabled(isLive)
            .help(isLive ? "This meeting is being recorded. Stop listening to delete it." : "Delete this meeting")
        }
    }

    private func commitRename() {
        library.rename(id, to: title)
        renaming = false
        load()
    }

    private func subtitle(_ r: MeetingRecord) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE d MMMM yyyy, h:mm a"
        return "\(f.string(from: r.startedAt)) · \(TimeText.clock(r.duration)) long · \(r.answers.count) \(r.answers.count == 1 ? "question" : "questions")"
    }

    /// Turns in order, with each answer after the turn that was going on when it was asked, as
    /// one selectable text (see MeetingTimelineText).
    static let fixHint = "Click a word to fix it, or select words and right-click › Fix…. To delete lines, select them and press Delete, or right-click a line."

    private func timeline(_ r: MeetingRecord) -> some View {
        MeetingTimelineText(record: saved.withPending(r), entries: entries, hidden: hideRepeats ? r.repeatedLineIndices : [], onFix: isLive ? nil : { line, range, to, everywhere, future in
            library.fix(id, line: line, range: range, to: to, everywhere: everywhere, future: future)
            load()
        }, onEndHere: isLive ? nil : { line in
            // A trim to that line's end: the audio after it goes too, and Undo trim brings it back.
            if r.lines.indices.contains(line) { runTrim(from: 0, to: r.lines[line].end) }
        }, onPlay: library.audio?.hasAudio(id) == true ? { lines in
            guard let audio = library.audio, let first = lines.min(), let last = lines.max(),
                  r.lines.indices.contains(first), r.lines.indices.contains(last) else { return }
            _ = audio
            player.play(from: r.lines[first].start, to: r.lines[last].end)
        } : nil, onToggle: { player.toggle() }, onStop: { player.stop() },
        onPlayFrom: { player.seek(to: $0, play: true) }, playingLine: playingLine(r),
        pending: saved.activity(for: id),
        onAsk: isLive ? nil : { kind, lines in saved.problem[id] = saved.ask(kind, meeting: id, lines: Array(lines)) },
        onSelect: { lines in
            if selectedLines != lines { selectedLines = lines }
            if saved.front?.meetingID == id { saved.front?.selection = lines }
        },
        onOpenAnswer: { answer in clicks += 1; focus = (answer, clicks) },
        locate: locate,
        onDelete: isLive ? nil : { lines in
            if let gone = library.deleteLines(id, lines) { deleted = gone }
            selectedLines = []
            load()
        })
    }

    /// The visible line under the player's position while it plays (or is paused mid-way).
    private func playingLine(_ r: MeetingRecord) -> Int? {
        guard player.hasAudio, player.isPlaying || player.position > 0 else { return nil }
        let hidden = hideRepeats ? r.repeatedLineIndices : []
        return r.lines.indices.last { !hidden.contains($0) && r.lines[$0].start <= player.position }
    }
}
