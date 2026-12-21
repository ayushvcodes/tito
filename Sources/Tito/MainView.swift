import AppKit
import TitoCore
import SwiftUI

/// The main window: past meetings, the repo index, how answers are doing, and diagnostics.
struct MainView: View {
    enum Page: Hashable {
        case live
        case meeting(UUID)
        case repos
        case repo(String)
        case pipeline
        case answers
        case diagnostics
    }

    let model: AppModel
    /// The only object this view watches: for the search field. Each part below watches only
    /// what it shows, so a transcript word, a keystroke or a helper heartbeat no longer rebuilds
    /// the whole split view, toolbar and search field (26 Nov review).
    @ObservedObject var library: MeetingLibrary
    @State private var page: Page?
    @State private var lastState: SessionController.State = .idle
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    init(model: AppModel) {
        self.model = model
        library = model.library
    }

    var body: some View {
        NavigationSplitView {
            Sidebar(model: model, library: library, page: $page)
                .searchable(text: $library.query, placement: .sidebar, prompt: "Search meetings")
                .navigationSplitViewColumnWidth(min: 220 * Theme.scale, ideal: 250 * Theme.scale)
        } detail: {
            // Whatever a page asks for, it can't raise the window's minimum height: a page taller
            // than the window is clipped, not centred off-screen (the 26 Nov blank window).
            DetailPage(model: model, page: $page)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        }
        .tint(Theme.signal)
        .toolbar {
            // The same control as at meeting size: full size can be on a shared screen too. It
            // stands alone, outside the toolbar's shared glass: inside it, the orange pill filled
            // the glass to its left, top and bottom edges while the icons sat inset (27 Nov).
            ToolbarItem {
                MainShareState(settings: model.settings)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarSpacer(.fixed)
            ToolbarItem {
                AppearanceButton(settings: model.settings)
            }
            ToolbarItem {
                Button { model.window.showMeeting(activate: true) } label: { Label("Meeting size", systemImage: "rectangle.compress.vertical") }
                    .help("Shrink Tito to meeting size: a small dark window that floats above your call")
            }
            // Outside the toolbar's shared glass, like the share control: the sweep is its own background.
            ToolbarItem {
                StartStopButton(model: model, session: model.session)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .onReceive(model.session.$state.removeDuplicates()) { state in
            // Act only on a real change: this subscription restarts when the view redraws and
            // replays the current state, which sent you back to Live every time you clicked
            // another page while listening (26 Nov).
            guard state != lastState else { return }
            lastState = state
            // Starting shows the meeting live; stopping shows it saved. Moved on the next turn of
            // the run loop, so the sidebar list has settled before its selection changes.
            DispatchQueue.main.async {
                if state == .listening { page = .live }
                if state == .idle, page == .live {
                    library.reload()
                    let id = model.session.meetingID
                    // Turn to the meeting's page first: sorted oldest first, it's on the last one.
                    page = library.reveal(id) ? .meeting(id) : nil
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .titoOpenMeeting)) { note in
            if let id = note.object as? UUID { library.reload(); library.reveal(id); page = .meeting(id) }
        }
        .onAppear {
            if model.session.isRunning { page = .live }
            library.reload()
            // The first time, setup has the screen to itself; it opens this window when it's left.
            if !model.settings.onboardingDone { openWindow(id: "setup"); dismissWindow(id: "main") }
        }
    }

    /// "Thu 3 Dec, 5:46 PM · 43:17 · 15.8 MB · 2 questions"; the size only when audio is saved.
    static func when(_ m: MeetingSummary, audioBytes: Int64 = 0) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE d MMM, h:mm a"
        let size = audioBytes > 0 ? " · \(ByteText.size(audioBytes))" : ""
        return "\(f.string(from: m.startedAt)) · \(TimeText.clock(m.duration))\(size) · \(m.answerCount) \(m.answerCount == 1 ? "question" : "questions")"
    }

    static func color(_ tone: HelperSummary.Tone) -> Color {
        switch tone {
        case .good: .green
        case .working: .yellow
        case .problem: .orange
        case .off: .secondary
        }
    }
}

/// The sidebar. Its rows never come and go when listening starts or stops: "Now" is always
/// there. Adding the row and moving the selection in one update left the list scrolled wrong
/// (26 Nov: the window showed the sidebar's last rows at the top and an empty page).
private struct Sidebar: View {
    let model: AppModel
    @ObservedObject var library: MeetingLibrary
    @Binding var page: MainView.Page?

    var body: some View {
        // Two lists sharing one selection: the meetings scroll in the space that's left, and
        // Repos and Tito stay pinned at the bottom (3 Dec: with 20-odd meetings they were
        // scrolled out of sight).
        VStack(spacing: 0) {
            MeetingSidebarList(session: model.session, library: library, page: $page)
            Divider()
            PinnedList(model: model, settings: model.settings, helper: model.helper, page: $page)
        }
    }
}

/// Repos and Tito, pinned under the meetings, with "Finish setting up" while notes can't be
/// written yet (21 Dec): setup can be left at any point, and this brings it back where it stands.
private struct PinnedList: View {
    let model: AppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var helper: HelperManager
    @Binding var page: MainView.Page?
    @Environment(\.openWindow) private var openWindow

    /// Both audio steps heard something and answers work, so notes can be written.
    private var setUp: Bool { settings.setupHeardRoom && settings.setupHeardCall && helper.isReady }

    var body: some View {
        List(selection: $page) {
            Section("Repos") {
                PipelineRow(ask: model.ask, settings: settings).tag(MainView.Page.pipeline)
                ReposRow(ask: model.ask).tag(MainView.Page.repos)
            }
            Section("Tito") {
                AnswersRow(helper: helper).tag(MainView.Page.answers)
                Label("Diagnostics", systemImage: "stethoscope").tag(MainView.Page.diagnostics)
                if !setUp {
                    Button {
                        NSApp.activate(ignoringOtherApps: true)
                        openWindow(id: "setup")
                    } label: {
                        Label("Finish setting up", systemImage: "checklist")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.signal)
                }
            }
        }
        .scrollDisabled(true)
        // Two section headers and four rows, at the system's sidebar sizes; one more while setup isn't done.
        .frame(height: (setUp ? 196 : 224) * Theme.scale)
    }
}

private struct PipelineRow: View {
    @ObservedObject var ask: AskController
    @ObservedObject var settings: AppSettings

    var body: some View {
        Label("Pipeline\(ask.pipeline == nil ? "" : " · \(settings.showBotPRs ? ask.pipelineOpen.all : ask.pipelineOpen.people) open")",
              systemImage: "arrow.triangle.pull")
    }
}

private struct ReposRow: View {
    @ObservedObject var ask: AskController

    var body: some View {
        Label("Repos · \(ask.entries.count)", systemImage: "books.vertical")
    }
}

private struct AnswersRow: View {
    @ObservedObject var helper: HelperManager

    var body: some View {
        Label {
            Text("Answers")
        } icon: {
            Circle().fill(MainView.color(helper.summary.tone)).frame(width: 8, height: 8)
        }
    }
}

/// The page for the sidebar's selection. It watches nothing itself; each page watches what it shows.
private struct DetailPage: View {
    let model: AppModel
    @Binding var page: MainView.Page?

    var body: some View {
        switch page {
        case .live:
            LiveMeetingView(model: model)
        case .meeting(let id):
            MeetingDetailView(library: model.library, saved: model.saved, notes: model.notes, id: id, entries: model.ask.entries,
                              isLive: model.session.isRunning && id == model.session.meetingID,
                              hideRepeats: !model.settings.showRepeats) { page = nil }
                .id(id)
        case .repos:
            ReposView(ask: model.ask) { page = .repo($0) }
        case .pipeline:
            PipelineView(ask: model.ask, settings: model.settings)
        case .repo(let name):
            RepoPage(ask: model.ask, name: name) { page = .repos }
        case .answers:
            AnswersStatusView(helper: model.helper, settings: model.settings)
        case .diagnostics:
            DiagnosticsView(model: model)
        case nil:
            WelcomeView(model: model)
        }
    }
}

private struct RepoPage: View {
    @ObservedObject var ask: AskController
    let name: String
    let onBack: () -> Void

    var body: some View {
        if let entry = ask.entries.first(where: { $0.name == name }) {
            RepoEntryView(entry: entry, ask: ask, onBack: onBack).id(name)
        } else {
            Text("This repo isn't in the index any more.").foregroundStyle(.secondary)
        }
    }
}

/// The "Visible to others" control, watching the setting so it redraws when it changes.
private struct MainShareState: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        ShareState(hidden: settings.hideFromScreenShare) { settings.hideFromScreenShare.toggle() }
    }
}

private struct StartStopButton: View {
    let model: AppModel
    @ObservedObject var session: SessionController

    var body: some View {
        Button { model.toggleListening() } label: {
            Label(session.state == .listening ? "Stop listening" : "Start listening",
                  systemImage: session.state == .listening ? "stop.circle" : "record.circle")
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(SweepButtonStyle())
        .disabled(session.isRunning && session.state != .listening)
    }
}

/// What the main window shows before anything is picked: one idea, one action.
private struct WelcomeView: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: Theme.s4) {
            // The app's own icon (the owl's eyes), as macOS draws it, so the welcome matches the Dock,
            // in a soft glow of the icon's six-colour mesh: the mesh moment of the restyle (5 Dec).
            ZStack {
                Theme.mesh
                    .frame(width: 300 * Theme.scale, height: 300 * Theme.scale)
                    .clipShape(Circle())
                    .blur(radius: 70)
                    .opacity(0.5)
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 128 * Theme.scale, height: 128 * Theme.scale)
            }
            .frame(height: 200 * Theme.scale)
            .accessibilityHidden(true)
            Text("Notes from every meeting,\neven on a headset.")
                .font(.system(size: 40 * Theme.scale, weight: .bold))
                .multilineTextAlignment(.center)
                .lineSpacing(2)
            Text("Tito hears both sides on this Mac: your microphone, and the call straight from Zoom, Meet or Slack, so headphones are fine. When the meeting ends, it writes the notes. Press \(model.settings.shortcuts.combo(for: .explainRecent)?.display ?? "a shortcut") from any app to ask what was just said means for your code. Past meetings appear on the left.")
                .font(Theme.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 440)
            Button { model.toggleListening() } label: {
                Label("Start listening", systemImage: "record.circle")
                    .font(.system(size: 17 * Theme.scale, weight: .semibold))
                    .padding(.horizontal, Theme.s3).padding(.vertical, Theme.s1)
            }
            .buttonStyle(SweepButtonStyle())
            .padding(.top, Theme.s2)
        }
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Flips Tito between light and dark; Settings › General also has System.
private struct AppearanceButton: View {
    @ObservedObject var settings: AppSettings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        Button { settings.appearance = dark ? "light" : "dark" } label: {
            Label(dark ? "Light" : "Dark", systemImage: dark ? "sun.max" : "moon")
        }
        .help(dark ? "Switch Tito to light" : "Switch Tito to dark")
    }
}
