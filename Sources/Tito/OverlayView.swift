import AppKit
import TitoCore
import SwiftUI

/// The overlay: dark glass over the call. The newest verdict at display size, older answers
/// as quiet lines, live captions at the foot, one input. Controls show while the pointer is
/// over it. Stop lives in the ⋯ menu, so a stray click can't end the meeting.
struct OverlayView: View {
    let model: AppModel
    @ObservedObject var overlay: WindowController
    @ObservedObject var session: SessionController
    @ObservedObject var ask: AskController
    @ObservedObject var helper: HelperManager
    @ObservedObject var settings: AppSettings
    @State private var hovering = false
    @State private var historyHeight: CGFloat = 0
    @State private var heroHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: AppModel, overlay: WindowController) {
        self.model = model
        self.overlay = overlay
        session = model.session
        ask = model.ask
        helper = model.helper
        settings = model.settings
    }

    var body: some View {
        Group {
            if overlay.expanded {
                expandedBody
            } else {
                compactBody
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { overlay.fitCompact(height: $0) }
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(minWidth: 340 * Theme.scale)
        // Neutral grey, not the blue accent: this window sits over your call and should never pull
        // the eye (5 Dec).
        .tint(.gray)
        .font(Theme.body)
        .onHover { hovering = $0 }
        .animation(Theme.fold(reduceMotion), value: ask.cards.map(\.id))
        .animation(Theme.fold(reduceMotion), value: ask.cards.map(\.expanded))
    }

    // MARK: - Layouts

    private var compactBody: some View {
        VStack(alignment: .leading, spacing: 18 * Theme.scale) {
            header
            notices
            if let hero = ask.cards.first(where: \.expanded) {
                // A long answer scrolls inside a capped area, so the ask box below always fits.
                ScrollView {
                    heroView(hero)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heroHeight = $0 }
                }
                .frame(height: min(max(heroHeight, 40), 360 * Theme.scale))
            } else if ask.cards.isEmpty {
                emptyState
            }
            history(limit: 3)
            if session.state == .listening, !session.transcript.lines.isEmpty {
                CaptionStrip(lines: session.transcript.lines)
            }
            askPill
        }
        .padding(.horizontal, 20 * Theme.scale)
        .padding(.top, 30 * Theme.scale)  // the window buttons sit above the header
        .padding(.bottom, 16 * Theme.scale)
    }

    private var expandedBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            header.padding(.horizontal, 20)
            AudioControls(live: session.live, volume: model.volume, settings: settings, active: session.state == .listening)
                .padding(.horizontal, 8)
            notices.padding(.horizontal, 20)
            if !ask.cards.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let hero = ask.cards.first(where: \.expanded) { heroView(hero) }
                        history(limit: nil)
                    }
                    .padding(.horizontal, 20)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { historyHeight = $0 }
                }
                .frame(height: min(max(historyHeight, 40), 340 * Theme.scale))
            }
            TranscriptListView(session: session, ask: ask)
            VStack(alignment: .leading, spacing: 8) {
                selectionLine
                askPill
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .padding(.top, 30)
    }

    private func heroView(_ card: AnswerCard) -> some View {
        HeroAnswer(card: card, entries: ask.entries, showActions: hovering,
                   onCopy: { ask.copy(card) },
                   onFold: { ask.toggle(card) },
                   onClose: { ask.dismiss(card) })
            .transition(reduceMotion ? .opacity : Theme.arrive)
    }

    @ViewBuilder private func history(limit: Int?) -> some View {
        let older = ask.cards.filter { !$0.expanded }
        if !older.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(limit.map { Array(older.prefix($0)) } ?? older) { card in
                    HistoryRow(card: card) { ask.toggle(card) }
                }
                if let limit, older.count > limit {
                    Button("\(older.count - limit) more in Expanded") { overlay.setExpanded(true) }
                        .buttonStyle(.plain).font(Stage.quiet).foregroundStyle(.primary.opacity(0.45)).padding(.top, 4)
                }
            }
        }
    }

    private var selectionLine: some View {
        HStack {
            MetaText(text: ask.selection.isEmpty ? "Nothing selected · questions use the last \(TimeText.span(settings.quickWindow))"
                                                 : "\(ask.selection.count) \(ask.selection.count == 1 ? "line" : "lines") selected")
            Spacer()
            Button(ask.selection.isEmpty ? "Select last 2 min" : "Clear") {
                ask.selection.isEmpty ? ask.selectLast(AskBuilder.defaultWindow) : ask.clearSelection()
            }
            .buttonStyle(.plain).font(Stage.quiet).foregroundStyle(.primary.opacity(0.6))
        }
    }

    private var askPill: some View {
        VStack(alignment: .leading, spacing: 6) {
            AskPill(ask: ask, window: settings.quickWindow, unavailable: model.askUnavailableReason,
                    explainKey: key(.explainSelection, "E"), checkKey: key(.checkSelection, "C"))
            if let reason = model.askUnavailableReason {
                Text(reason).font(Stage.quiet).foregroundStyle(.primary.opacity(0.45)).padding(.leading, 14)
            } else if let problem = ask.problem {
                WarningRow(text: problem)
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(session.state == .listening ? "Listening." : "Ready when the meeting is.")
                .font(.system(size: 22 * Theme.scale, weight: .bold)).tracking(-0.3)
            Text("From any app, \(key(.explainRecent, "⌥⌘E")) explains and \(key(.checkRecent, "⌥⌘K")) checks the last \(TimeText.span(settings.quickWindow)).")
                .font(Stage.quiet).foregroundStyle(.primary.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var notices: some View {
        ListeningReminderBanner(calls: model.calls, stop: { model.session.stop() })
        if let warning = session.audioWarning, session.state == .listening {
            WarningRow(text: warning)
        }
        if let problem = session.problem, session.state == .listening {
            WarningRow(text: problem)
        }
        if session.othersSilent && session.state == .listening {
            WarningRow(text: "The call is silent.",
                       detail: "If a call is playing on this Mac, allow Tito in Screen & System Audio Recording, then start again.",
                       action: ("Open Settings", Self.openAudioSettings))
        }
        if helper.summary.tone == .problem || helper.summary.tone == .off {
            WarningRow(text: helper.summary.headline,
                       action: helper.summary.action.map { action in (action.label, { helper.perform(action) }) })
                .help(helper.summary.detail ?? "")
        }
    }

    static func openAudioSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func key(_ action: ShortcutAction, _ fallback: String) -> String {
        settings.shortcuts.combo(for: action)?.display ?? fallback
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            status
            Spacer(minLength: 4)
            ShareState(hidden: settings.hideFromScreenShare) { settings.hideFromScreenShare.toggle() }
            Button { overlay.showFull() } label: {
                Label("Full size", systemImage: "arrow.up.left.and.arrow.down.right").labelStyle(.iconOnly)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary.opacity(0.6))
            .help("Full size: meetings, repos and the whole transcript")
            .opacity(hovering ? 1 : 0)
            moreMenu.opacity(hovering ? 1 : 0)
            if canStart {
                Button("Start listening") { model.toggleListening() }.buttonStyle(StagePrimaryButton())
            }
        }
    }

    private var canStart: Bool {
        switch session.state {
        case .idle, .failed: true
        default: false
        }
    }

    @ViewBuilder private var status: some View {
        switch session.state {
        case .idle:
            MetaText(text: "Not listening")
        case .preparing(let message):
            Text(message).font(Stage.quiet).foregroundStyle(.primary.opacity(0.6)).lineLimit(1)
        case .listening:
            TimelineView(.periodic(from: .now, by: 1)) { _ in LiveClock(text: TimeText.clock(session.elapsed())) }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Listening, \(TimeText.clock(session.elapsed()))")
        case .stopping:
            MetaText(text: "Saving the meeting…")
        case .failed(let message):
            WarningRow(text: message)
        }
    }

    private var moreMenu: some View {
        Menu {
            if session.state == .listening {
                Button("Stop listening") { model.toggleListening() }
                    .keyboardShortcut(for: settings.shortcuts.combo(for: .toggleListening))
                Divider()
            }
            Button(overlay.expanded ? "Compact: answers only" : "Expanded: with the transcript") {
                overlay.setExpanded(!overlay.expanded)
            }
            .keyboardShortcut(for: settings.shortcuts.combo(for: overlay.expanded ? .compactOverlay : .expandedOverlay))
            Button(settings.hideFromScreenShare ? "Show in screen share" : "Hide from screen share") {
                settings.hideFromScreenShare.toggle()
            }
            Divider()
            Button("Full size") { overlay.showFull() }
            Button("Hide Tito") { overlay.hide() }
                .keyboardShortcut(for: settings.shortcuts.combo(for: .toggleOverlay))
        } label: {
            Label("More", systemImage: "ellipsis").labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Stop listening, overlay size, screen share")
    }

    static func clock(_ seconds: Double) -> String { TimeText.clock(seconds) }
}

/// Whether others can see the overlay when you share your screen. A quiet eye when it's
/// hidden; spelled out in orange when it isn't, because that's the state that can cost you.
struct ShareState: View {
    let hidden: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Group {
                if hidden {
                    Image(systemName: "eye.slash").font(.system(size: 13 * Theme.scale)).foregroundStyle(.primary.opacity(0.42))
                } else {
                    // An explicit icon and text, not a Label: a window toolbar shows a Label as its
                    // icon only, which left the eye alone in a pill with no room on its left (27 Nov).
                    HStack(spacing: 5) {
                        Image(systemName: "eye")
                        Text("Visible to others")
                    }
                        .font(.system(size: 12 * Theme.scale, weight: .semibold))
                        .padding(.leading, 10).padding(.trailing, 11).padding(.vertical, 4)
                        .background(Capsule().fill(Theme.warning))
                        .foregroundStyle(.black)
                        .fixedSize()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(hidden ? "Hidden from screen share. Click to let people you share with see it."
                     : "People you share your screen with can see this. Click to hide it.")
        .accessibilityLabel(hidden ? "Hidden from screen share" : "Visible to others in screen share")
    }
}
