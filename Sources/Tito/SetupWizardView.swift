import AppKit
import TitoCore
import SwiftUI

/// Setting Tito up (21 Dec): a wizard with the window to itself, four steps across the top, each
/// marked needed or optional and done, current or still to do. It opens where setup stands
/// (SetupProgress), never back at the start, and can be left at any point: the sidebar's
/// "Finish setting up" and Help › Set up Tito again… bring it back.
///
/// Before, setup was a small window over the main one, ending with "Turn on answers" and "you can
/// skip this: transcription works without answers", though skipping it also meant no notes, and
/// its checklist was squeezed to two of its four lines (clean-account test, 21 Dec).
struct SetupWizardView: View {
    let model: AppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var helper: HelperManager
    @StateObject private var test = AudioTest()
    /// Nil until the window opens, then where setup stands.
    @State private var page: Page?
    /// The first time setup opens, the main window waits for it (MainView), and opens when it's left.
    private let firstRun: Bool
    @Environment(\.dismissWindow) private var dismissWindow

    enum Page: Equatable { case intro, step(SetupStep), summary }

    init(model: AppModel) {
        self.model = model
        settings = model.settings
        helper = model.helper
        firstRun = !model.settings.onboardingDone
    }

    var body: some View {
        // Re-read every 2 s: the helper writes what it learns in the background.
        TimelineView(.periodic(from: .now, by: 2)) { context in
            let progress = progress(now: context.date)
            Group {
                switch page ?? .intro {
                case .intro: intro(progress)
                case .step(let step): stepPage(step, progress)
                case .summary: summary(progress)
                }
            }
            .onAppear { if page == nil { page = start(progress) } }
        }
        .font(Theme.body)
        .controlSize(.large)
        .tint(Theme.signal)
        .frame(width: 820 * Theme.scale, height: 600 * Theme.scale)
        .onChange(of: test.heardRoom) { _, heard in if heard { settings.setupHeardRoom = true } }
        .onChange(of: test.heardCall) { _, heard in if heard { settings.setupHeardCall = true } }
        .onDisappear { test.stop(); left() }
    }

    private func progress(now: Date) -> SetupProgress {
        SetupProgress(heardRoom: settings.setupHeardRoom || test.heardRoom,
                      heardCall: settings.setupHeardCall || test.heardCall,
                      checklist: helper.checklist(settings: settings, providers: model.files?.providerStatuses() ?? [:], now: now))
    }

    /// The intro only the first time, with nothing done yet; after that, the first step left.
    private func start(_ progress: SetupProgress) -> Page {
        if firstRun && progress.firstOpen == .microphone { return .intro }
        return progress.firstOpen.map { .step($0) } ?? .summary
    }

    // MARK: - Pages

    private func intro(_ progress: SetupProgress) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Set up Tito").font(Theme.title)
            Text("Tito writes notes from your meetings, also when you use headphones. Tito can also explain what people say, with your own code. Setup has four steps and takes about five minutes. You can skip the last step.")
            Text("Tito makes the transcript on this Mac. Tito sends the text to your AI only to write notes and to answer your questions. To stop automatic notes, go to Settings › Meetings.")
                .foregroundStyle(.secondary)
            Text("For notes and answers, you need:").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                need("An AI", "Claude Code with your Claude plan, or an API key from Anthropic, OpenAI, OpenRouter or Google.",
                     link: ("Get Claude Code", "https://claude.com/claude-code"))
                need("Apple's command-line tools", "Free tools from Apple. The helper installer checks for them. If they are missing, it opens Apple's installer.")
                need("Node.js and pnpm (only for an API key)", "If they are missing, setup gives you a download and a command to copy.")
            }
            .padding(.leading, 4)
            Spacer()
            HStack {
                Button("Set up later") { leave() }
                Spacer()
                Button("Start") { page = .step(.microphone) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return)
            }
        }
        .padding(28 * Theme.scale)
    }

    private func stepPage(_ step: SetupStep, _ progress: SetupProgress) -> some View {
        VStack(spacing: 0) {
            SetupStepBar(progress: progress, current: step) { page = .step($0) }
                .padding(.horizontal, 28 * Theme.scale)
                .padding(.vertical, Theme.s4)
            Divider()
            ScrollView {
                Group {
                    switch step {
                    case .microphone: SetupMicrophoneStep(test: test)
                    case .callAudio: SetupCallAudioStep(test: test)
                    case .notes: SetupNotesStep(helper: helper, settings: settings, files: model.files)
                    case .code: SetupCodeStep(helper: helper, settings: settings, files: model.files)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(28 * Theme.scale)
            }
            .scrollIndicators(.automatic)
            Divider()
            footer(step, done: progress.isDone(step))
        }
        .onAppear { if step == .notes || step == .code { test.stop() } }
    }

    private func footer(_ step: SetupStep, done: Bool) -> some View {
        HStack(spacing: Theme.s3) {
            Button("Back") { back(from: step) }
            Spacer()
            if done {
                Button("Continue") { forward(from: step) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return)
            } else {
                // Every step can be skipped, and the button says what that costs.
                Text(step.skipCost).font(Theme.small).foregroundStyle(.secondary)
                Button("Skip") { forward(from: step) }
                Button("Continue") {}.buttonStyle(.borderedProminent).disabled(true)
            }
        }
        .padding(.horizontal, 28 * Theme.scale)
        .padding(.vertical, Theme.s4)
    }

    private func summary(_ progress: SetupProgress) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(progress.neededDone ? "Tito is ready" : "Tito works, but some parts are off").font(Theme.title)
            Text("This page shows what works. To set up the other parts later, click Finish setting up in the sidebar, or select Help › Set up Tito again….")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) {
                outcome("Transcripts of your meetings", on: progress.isDone(.microphone) && progress.isDone(.callAudio),
                        off: "Tito does not hear both sides yet.", step: progress.isDone(.microphone) ? .callAudio : .microphone)
                outcome("Notes and answers", on: progress.isDone(.notes),
                        off: "Off. The helper or your AI is not ready.", step: .notes)
                outcome("Answers that use your code", on: progress.isDone(.code), off: "Off. You did not select a repos folder.", step: .code)
            }
            Spacer()
            HStack {
                Button("Back") { page = .step(.code) }
                Spacer()
                Button("Start using Tito") { leave() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return)
            }
        }
        .padding(28 * Theme.scale)
    }

    // MARK: - Parts

    private func outcome(_ title: String, on: Bool, off: String, step: SetupStep) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? .green : .secondary)
                .accessibilityLabel(on ? "On" : "Off")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.bodyStrong)
                if !on { Text(off).font(Theme.small).foregroundStyle(.secondary) }
            }
            Spacer()
            if !on { Button("Set up") { page = .step(step) }.controlSize(.regular) }
        }
    }

    private func need(_ title: String, _ detail: String, link: (label: String, url: String)? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.bodyStrong)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let link, let url = URL(string: link.url) { Link(link.label, destination: url) }
            }
        }
    }

    // MARK: - Moving

    private func back(from step: SetupStep) {
        if let previous = SetupStep(rawValue: step.rawValue - 1) { page = .step(previous) } else { page = .intro }
    }

    private func forward(from step: SetupStep) {
        if let next = SetupStep(rawValue: step.rawValue + 1) { page = .step(next) } else { page = .summary }
    }

    /// Closes setup where it stands. Closing the window does the same (left()).
    private func leave() {
        dismissWindow(id: "setup")
    }

    /// Setup is left, finished or not: it won't open by itself again, and the first time, the
    /// main window it kept closed opens now.
    private func left() {
        settings.onboardingDone = true
        if firstRun { model.window.showFull() }
    }
}

/// Setup's steps across the top: each with its name, what it's for, and done (green, ticked),
/// current (blue) or still to do (grey). Any step can be opened from here.
private struct SetupStepBar: View {
    let progress: SetupProgress
    let current: SetupStep
    let open: (SetupStep) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Theme.s3) {
            ForEach(SetupStep.allCases, id: \.self) { step in
                Button { open(step) } label: { item(step) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(step.title), \(step.need), \(progress.isDone(step) ? "done" : step == current ? "current" : "to do")")
            }
        }
    }

    private func item(_ step: SetupStep) -> some View {
        let done = progress.isDone(step)
        let color: Color = done ? .green : step == current ? Theme.signal : Color.secondary.opacity(0.25)
        return VStack(alignment: .leading, spacing: 5) {
            Capsule().fill(color).frame(height: 4)
            HStack(spacing: 4) {
                if done { Image(systemName: "checkmark").foregroundStyle(.green) }
                Text(step.title).font(Theme.bodyStrong).foregroundStyle(step == current ? Theme.signal : .primary)
            }
            Text(caption(step)).font(Theme.small).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func caption(_ step: SetupStep) -> String {
        guard let parts = progress.partsDone(step), !progress.isDone(step) else { return step.need }
        return "\(step.need) · \(parts.done) of \(parts.of) done"
    }
}
