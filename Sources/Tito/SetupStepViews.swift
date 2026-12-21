import AppKit
import TitoCore
import SwiftUI

// Setup's four step pages (21 Dec): what each asks of you, with its live check. The window, the
// step bar and the buttons are in SetupWizardView; what counts as done is SetupProgress.

struct SetupMicrophoneStep: View {
    @ObservedObject var test: AudioTest

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Let Tito hear you").font(Theme.headline)
            Text("Tito writes down what people say near your Mac. This happens on your Mac, and Tito sends nothing. Tito keeps the audio of each meeting for \(AudioRetention.defaultDays) days, so you can play it back. To change this, go to Settings › Meetings. Speak now. The Room bar moves.")
                .foregroundStyle(.secondary)
            SetupMeter(label: "Room", dbfs: test.levels.me, heard: test.heardRoom)
            Button(test.running ? "Listening…" : "Allow the microphone and test it") { test.start() }
                .disabled(test.running)
        }
    }
}

struct SetupCallAudioStep: View {
    @ObservedObject var test: AudioTest

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Let Tito hear your calls").font(Theme.headline)
            Text("Play a video or a call on this Mac. You can use headphones. Tito gets the sound directly from the app. The Call bar moves. macOS can ask you to let Tito record audio from other apps.")
                .foregroundStyle(.secondary)
            SetupMeter(label: "Room", dbfs: test.levels.me, heard: test.heardRoom)
            SetupMeter(label: "Call", dbfs: test.levels.others, heard: test.heardCall)
            if test.running && !test.heardCall {
                WarningRow(text: "The Call bar does not move.",
                           detail: "If a video plays, turn on Tito in Screen & System Audio Recording. Then test again.",
                           action: ("Open Settings", OverlayView.openAudioSettings))
            }
            Button(test.running ? "Restart the test" : "Test call audio") { test.stop(); test.start() }
        }
        .onAppear { if !test.running { test.start() } }
    }
}

struct SetupNotesStep: View {
    @ObservedObject var helper: HelperManager
    @ObservedObject var settings: AppSettings
    let files: BridgeFiles?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Turn on notes and answers").font(Theme.headline)
            Text("Tito uses an AI to write meeting notes and to answer your questions. The AI only reads. It cannot change your files or use the web. Complete each item below. When an item is done, the next item opens.")
                .foregroundStyle(.secondary)
            AnswersChecklistView(helper: helper, settings: settings, files: files, parts: [.tools, .helper, .agent], inlineAgent: true)
        }
    }
}

struct SetupCodeStep: View {
    @ObservedObject var helper: HelperManager
    @ObservedObject var settings: AppSettings
    let files: BridgeFiles?
    /// What was found in the folder chosen here; nil until one is chosen. The default folder
    /// can't be checked before that: the sandbox only lets Tito read a folder you pick.
    @State private var scan: RepoScan?
    /// The folder `scan` is of. The Your repos line's own Choose button changes the folder
    /// without scanning, and the old result stayed on screen (clean-account test, 21 Dec).
    @State private var scanned: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Let answers use your code").font(Theme.headline)
            Text("Select the folder that holds your repos. Then answers can use your own code. Tito makes its own copies of your repos. Tito does not change your folders or branches. You can skip this step. Notes do not need it.")
                .foregroundStyle(.secondary)
            HStack {
                Text(settings.workspace).font(Theme.mono).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Choose…") { choose() }
            }
            if let scan, scanned == settings.workspace {
                if scan.repos.isEmpty {
                    WarningRow(text: "No GitHub repos in this folder or in its folders.",
                               detail: "Select the folder that holds your repos. This is the folder where you use git clone.")
                } else {
                    Text("Found \(scan.repos.count) GitHub \(scan.repos.count == 1 ? "repo" : "repos"): \(scan.names()).")
                }
                if !scan.skipped.isEmpty {
                    Text(Self.skippedText(scan.skipped)).font(Theme.small).foregroundStyle(.secondary)
                }
            }
            AnswersChecklistView(helper: helper, settings: settings, files: files, parts: [.repos])
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: settings.workspace)
        panel.prompt = "Use this folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.workspace = url.path
        scan = RepoScan.scan(url)
        scanned = url.path
        try? files?.checkRepos()
    }

    /// "Left out: notes and site, because their remote isn't on GitHub." Names up to three.
    static func skippedText(_ names: [String]) -> String {
        let shown = names.count <= 3 ? names.joined(separator: ", ") : "\(names.count) git folders"
        return "Not included: \(shown). \(names.count == 1 ? "It is" : "They are") not on GitHub. Tito reads only GitHub repos."
    }
}

struct SetupMeter: View {
    let label: String
    let dbfs: Double
    let heard: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(label).frame(width: 44, alignment: .leading)
            ProgressView(value: max(0, min(1, (dbfs - AudioLevel.floor) / -AudioLevel.floor)))
            Image(systemName: heard ? "checkmark.circle.fill" : "circle").foregroundStyle(heard ? .green : .secondary)
        }
    }
}
