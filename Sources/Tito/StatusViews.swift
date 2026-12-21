import TitoCore
import SwiftUI

/// How answers are doing, in plain words, with the one thing to do about it.
struct AnswersStatusView: View {
    @ObservedObject var helper: HelperManager
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(MainView.color(helper.summary.tone)).frame(width: 10, height: 10).padding(.top, 5)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(helper.summary.headline).font(Theme.headline)
                        if let detail = helper.summary.detail { Text(detail).foregroundStyle(.secondary) }
                    }
                }
                if let action = helper.summary.action {
                    Button(action.label) { helper.perform(action) }.buttonStyle(.borderedProminent)
                }
                if helper.isRunning {
                    Button("Turn off answers") { helper.turnOff() }
                }
            }
            Section("Run it in the background") {
                Text("Install it once: Show the installer in Finder and double-click \"Install Tito helper\". It then runs in the background and starts when you log in. Turn off answers, Uninstall Tito… in the Tito menu, or deleting Tito removes it; \"Uninstall Tito helper\" does the same by hand.")
                HStack {
                    Button("Show the installer in Finder") { helper.showInstallerInFinder() }
                    Button("Show the uninstaller") { helper.showUninstallerInFinder() }
                }
                Text("For a one-off run in a Terminal window instead, double-click \"Start Tito helper\" in the same folder.")
                    .font(Theme.small).foregroundStyle(.secondary)
            }
            Section("What this is") {
                Text("Tito answers questions by reading your code with the agent you chose in Settings › Answers, on this Mac, with your own account or API key, and writes meeting notes from the transcript with the same agent. It only ever reads: it can't change files or browse the web, and every agent runs inside a macOS sandbox that blocks writing to your files. It works from private copies of your repos at dev, so your own folders and branches are never touched.")
                Text("It runs in the background and refreshes its notes on your repos and the pull requests at \(RefreshTimes.text(settings.refreshTimes)) while Tito is open (Settings › Answers), and before a Check when the last refresh is more than an hour old. The Tito app itself never connects to anything.")
                    .foregroundStyle(.secondary)
            }
            Section("Repos folder") {
                Text(settings.workspace).textSelection(.enabled)
            }
            if let error = helper.status?.lastError {
                Section("Last problem") { Text(error).foregroundStyle(.secondary).textSelection(.enabled) }
            }
        }
        .formStyle(.grouped)
        .font(Theme.body)
        .tint(Theme.signal)
    }
}

/// For checking how Tito is working: speed, audio levels, shortcuts macOS refused,
/// and the helper's log.
struct DiagnosticsView: View {
    let model: AppModel
    @ObservedObject var session: SessionController
    @State private var log = ""

    init(model: AppModel) {
        self.model = model
        session = model.session
    }

    var body: some View {
        Form {
            Section("How fast words appear (this session)") {
                LatencyRows(live: session.live, row: stats)
            }
            Section("Audio") {
                LiveLevelBar(live: session.live, active: session.state == .listening)
                Text("Call audio: \(session.othersAudio)").foregroundStyle(.secondary)
            }
            if !model.refusedShortcuts.isEmpty {
                Section("Shortcuts macOS didn't accept") {
                    ForEach(Array(model.refusedShortcuts), id: \.self) { action in
                        Text("\(action.title): macOS didn't accept these keys. Pick different ones in Settings > Shortcuts.")
                    }
                }
            }
            Section("Helper log") {
                ScrollView {
                    Text(log.isEmpty ? "Nothing logged yet." : log)
                        .font(Theme.mono)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 220)
                Button("Reload") { reload() }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: reload)
    }

    private func reload() {
        log = model.files?.helperLogTail() ?? ""
    }

    private func stats(_ label: String, _ s: LatencyMeter.Stats) -> some View {
        LabeledContent(label) {
            if s.count == 0 {
                Text("no samples yet").foregroundStyle(.secondary)
            } else {
                Text("p50 \(ms(s.p50)) · p95 \(ms(s.p95)) · max \(ms(s.max)) · \(s.count) samples").monospacedDigit()
            }
        }
    }

    private func ms(_ seconds: Double) -> String {
        "\(Int((seconds * 1000).rounded())) ms"
    }
}

/// How fast words appear, watching only the live numbers.
private struct LatencyRows<Row: View>: View {
    @ObservedObject var live: LiveNumbers
    let row: (String, LatencyMeter.Stats) -> Row

    var body: some View {
        row("First text", live.firstText)
        row("Settled text", live.finalText)
    }
}
