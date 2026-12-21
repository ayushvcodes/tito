import SwiftUI
import TitoCore

/// The two tabs on the right of a meeting, live or saved (10 Dec): its answers and its notes.
enum MeetingSideTab: String, CaseIterable, Identifiable {
    case answers = "Answers"
    case notes = "Notes"
    var id: String { rawValue }
}

struct MeetingSideTabs: View {
    @Binding var tab: MeetingSideTab
    var answerCount: Int

    var body: some View {
        Picker("Show", selection: $tab) {
            Text(answerCount > 0 ? "Answers (\(answerCount))" : "Answers").tag(MeetingSideTab.answers)
            Text("Notes").tag(MeetingSideTab.notes)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, Theme.s3)
        .padding(.vertical, Theme.s2)
    }
}

/// A meeting's notes: being written, written (with Copy and Write again, and a note when the
/// transcript has changed since), failed, or not yet asked for. See NotesController.
struct NotesPane: View {
    @ObservedObject var notes: NotesController
    @ObservedObject var library: MeetingLibrary
    let meeting: UUID
    let entries: [RepoIndexEntry]
    /// The meeting being recorded: its notes so far, and the real ones when it ends.
    var isLive = false
    /// Settings › Meetings › Write notes when a meeting ends, and an agent they run with (Claude Code).
    var automatic = true

    var body: some View {
        let record = library.load(meeting)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.s3) {
                if let pending = notes.pending[meeting] {
                    writing(pending)
                } else if let record, let written = record.notes, let markdown = written.markdown {
                    if NotesBuilder.isStale(written, record: record, hidden: notes.hidden(record)) {
                        WarningRow(text: isLive ? "More has been said since these notes." : "The transcript changed since these notes.",
                                   action: ("Write again", { notes.write(meeting: meeting) }))
                    }
                    MarkdownText(markdown, entries: entries)
                    footer(written, markdown: markdown, title: record.title)
                    if let error = written.error {
                        WarningRow(text: "Writing them again didn't work: \(error)")
                    }
                } else if record?.notes?.removed == true {
                    WarningRow(text: "These notes were taken away because lines they were written from were deleted.",
                               action: ("Write notes", { notes.write(meeting: meeting) }))
                } else if let error = record?.notes?.error {
                    WarningRow(text: "The notes couldn't be written: \(error)", action: ("Try again", { notes.write(meeting: meeting) }))
                } else {
                    empty(record)
                }
                if let problem = notes.problem[meeting] {
                    Text(problem).font(Theme.small).foregroundStyle(.orange)
                }
            }
            .padding(Theme.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func writing(_ pending: NotesController.Pending) -> some View {
        VStack(alignment: .leading, spacing: Theme.s2) {
            HStack(spacing: Theme.s2) {
                ProgressView().controlSize(.small)
                Text("Writing notes · \(pending.activity)").font(Theme.small).foregroundStyle(.secondary)
            }
            if let markdown = pending.markdown { MarkdownText(markdown, entries: entries).opacity(0.8) }
        }
    }

    private func footer(_ written: MeetingNotes, markdown: String, title: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.s2) {
            Text(caption(written)).font(Theme.small).foregroundStyle(.secondary)
            Spacer()
            CopiedButton {
                Clipboard.write(html: AnswerClipboard.html(SourceLinks.linkify(markdown, entries: entries), entries: entries),
                                plain: AnswerClipboard.plain(markdown))
            }
            .help("Copy the notes (rich text for Slack)")
            Button(isLive ? "Notes so far" : "Write again") { notes.write(meeting: meeting) }
                .help("Write the notes again from the transcript as it is now")
        }
        .padding(.top, Theme.s2)
    }

    private func caption(_ written: MeetingNotes) -> String {
        let time = written.createdAt.formatted(date: .omitted, time: .shortened)
        let how = written.automatic ? "Written when the meeting ended" : "Written at \(time)"
        return written.automatic ? "\(how), \(time)" : how
    }

    @ViewBuilder private func empty(_ record: MeetingRecord?) -> some View {
        let words = record.map { NotesBuilder.wordCount(NotesBuilder.lines($0, hidden: notes.hidden($0))) } ?? 0
        if isLive {
            Text(automatic
                 ? "The notes are written when the meeting ends: a summary, decisions, action items and open questions."
                 : "Notes aren't written by themselves for this meeting (Settings › Meetings: they need Claude through your subscription, and the setting on). Write them here whenever you like.")
                .font(Theme.body).foregroundStyle(.secondary)
            Button("Notes so far") { notes.write(meeting: meeting) }.disabled(words == 0)
        } else {
            Text(words < NotesBuilder.minimumWords && words > 0
                 ? "No notes: too little was said for notes by themselves. You can still write them."
                 : "No notes for this meeting yet: a summary, decisions, action items and open questions, from the whole transcript.")
                .font(Theme.body).foregroundStyle(.secondary)
            Button("Write notes") { notes.write(meeting: meeting) }.disabled(words == 0)
        }
    }
}
