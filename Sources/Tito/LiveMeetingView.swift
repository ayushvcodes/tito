import TitoCore
import SwiftUI

/// The meeting happening now, in the main window: the live transcript on the left, answers
/// and the ask bar on the right. Selected by itself when you start listening.
struct LiveMeetingView: View {
    let model: AppModel
    @ObservedObject var session: SessionController
    @ObservedObject var ask: AskController
    @ObservedObject var settings: AppSettings
    @ObservedObject var helper: HelperManager
    @ObservedObject var notes: NotesController
    @State private var sideTab: MeetingSideTab = .answers

    init(model: AppModel) {
        self.model = model
        session = model.session
        ask = model.ask
        settings = model.settings
        helper = model.helper
        notes = model.notes
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.s3) {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    if session.state == .listening {
                        Text("Listening").font(Theme.title)
                        RecordingPill(text: TimeText.clock(session.elapsed()))
                    } else {
                        Text("Not listening").font(Theme.title).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                CopyTranscriptButton { ask.copyTranscript() }
                    .disabled(session.transcript.lines.isEmpty)
                    .help("Copy everything said so far, just the words, a paragraph per turn. To copy part of it, select lines (shift-click for a range, ⌘A for all), then press ⌘C.")
                Button(session.state == .listening ? "Stop listening" : "Start listening") { model.toggleListening() }
                    .buttonStyle(SweepButtonStyle())
                    .disabled(session.isRunning && session.state != .listening)
            }
            .padding(.horizontal, Theme.s5)
            .padding(.vertical, Theme.s3)
            AudioControls(live: session.live, volume: model.volume, settings: settings, active: session.state == .listening)
                .padding(.horizontal, Theme.s2)
            if session.othersSilent { SilenceWarning() }
            ListeningReminderBanner(calls: model.calls, stop: { model.session.stop() }, showsNotificationsOff: true)
                .padding(.horizontal, Theme.s3).padding(.bottom, Theme.s2)
            if let warning = session.audioWarning, session.state == .listening {
                WarningRow(text: warning).padding(.horizontal, Theme.s3).padding(.bottom, Theme.s2)
            }
            if let problem = session.problem, session.state == .listening {
                WarningRow(text: problem).padding(.horizontal, Theme.s3).padding(.bottom, Theme.s2)
            }
            if let deleted = session.lastDeletion {
                DeletedLinesBanner(count: deleted.count, onUndo: { model.undoLiveDelete() }, onClose: { session.dismissDeletion() })
                    .padding(.horizontal, Theme.s3).padding(.bottom, Theme.s2)
            }
            Divider()
            HStack(spacing: 0) {
                TranscriptListView(session: session, ask: ask, onDelete: { model.deleteLiveLines($0) })
                    .frame(minWidth: 320 * Theme.scale, maxWidth: .infinity)
                Divider()
                VStack(spacing: 0) {
                    MeetingSideTabs(tab: $sideTab, answerCount: ask.cards.count)
                    Divider()
                    if sideTab == .notes {
                        NotesPane(notes: notes, library: model.library, meeting: session.meetingID, entries: ask.entries,
                                  isLive: session.isRunning,
                                  automatic: settings.writeNotesAtEnd && (Provider(rawValue: settings.provider)?.writesNotesWithoutTools ?? false))
                    } else if ask.cards.isEmpty {
                        Text("Select lines on the left, or press Explain or Check to ask about the last \(TimeText.span(settings.quickWindow)).")
                            .font(Theme.body)
                            .foregroundStyle(.secondary)
                            .padding(Theme.s4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Spacer()
                    } else {
                        ScrollView { AnswerCardsView(ask: ask) }
                    }
                    if sideTab == .answers {
                        Divider()
                        AskBar(ask: ask, window: settings.quickWindow, expanded: true, unavailable: model.askUnavailableReason)
                    }
                }
                .frame(minWidth: 320 * Theme.scale, idealWidth: 400 * Theme.scale, maxWidth: 480 * Theme.scale)
                // At the end of the meeting the notes are written by themselves: show them as they come.
                .onChange(of: notes.pending[session.meetingID]?.automatic) { _, automatic in if automatic == true { sideTab = .notes } }
                // A new meeting starts on its answers.
                .onChange(of: session.meetingID) { _, _ in sideTab = .answers }
            }
        }
    }
}
