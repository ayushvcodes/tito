import AppKit
import TitoCore
import SwiftUI

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            GeneralSettings(settings: model.settings).tabItem { Label("General", systemImage: "gearshape") }
            ShortcutSettings(model: model, settings: model.settings).tabItem { Label("Shortcuts", systemImage: "keyboard") }
            AnswerSettings(settings: model.settings, helper: model.helper, ask: model.ask, files: model.files).tabItem { Label("Answers", systemImage: "text.bubble") }
            MeetingSettings(settings: model.settings, library: model.library,
                            liveID: { model.session.isRunning ? model.session.meetingID : nil }).tabItem { Label("Meetings", systemImage: "tray.full") }
            UsageSettings(files: model.files).tabItem { Label("Usage", systemImage: "chart.bar") }
        }
        .font(Theme.body)
        .controlSize(.large)
        .frame(width: 600 * Theme.scale)
        .padding(.vertical, 8)
        .tint(Theme.signal)
    }
}

private struct GeneralSettings: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Picker("Appearance", selection: $settings.appearance) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .pickerStyle(.segmented)
            Text("System follows macOS. Applies to every Tito window, meeting size included.")
                .font(Theme.small).foregroundStyle(.secondary)
            Toggle("Start listening when a call begins", isOn: $settings.startOnCall)
            Text("When Zoom, Slack, Teams, Meet or another app starts using your microphone. Either way, Tito never stops by itself: a minute after a call ends, and after 10 minutes of silence, it reminds you it's still listening, then every 5 minutes.")
                .font(Theme.small).foregroundStyle(.secondary)
            Toggle("Hide Tito when sharing your screen", isOn: $settings.hideFromScreenShare)
            Toggle("Cancel echo from your speakers", isOn: $settings.echoCancellation)
            Text("Stops the call, played on your speakers, from being transcribed again as Room. Takes effect the next time you start listening.")
                .font(Theme.small).foregroundStyle(.secondary)
            Picker("Quick questions look back", selection: $settings.quickWindow) {
                Text("15 seconds").tag(15.0)
                Text("30 seconds").tag(30.0)
                Text("1 minute").tag(60.0)
                Text("2 minutes").tag(120.0)
            }
            Text("How much of the meeting Explain, Check and Ask use when no lines are selected.")
                .font(Theme.small).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

private struct ShortcutSettings: View {
    let model: AppModel
    @ObservedObject var settings: AppSettings
    @State private var message: String?

    var body: some View {
        Form {
            Section("Work from any app") {
                ForEach(ShortcutAction.allCases.filter { $0.scope == .global }, id: \.self) { row($0) }
                Text("If these keys also do something in another app, both may respond, and macOS doesn't tell Tito. If that happens, pick different keys here.")
                    .font(Theme.small).foregroundStyle(.secondary)
            }
            Section("While Tito's window is focused") {
                ForEach(ShortcutAction.allCases.filter { $0.scope == .inApp }, id: \.self) { row($0) }
            }
            if let message {
                WarningRow(text: message)
            }
            Button("Restore defaults") {
                settings.restoreShortcuts()
                model.installShortcuts()
                message = nil
            }
        }
        .formStyle(.grouped)
        .frame(height: 520 * Theme.scale)
    }

    private func row(_ action: ShortcutAction) -> some View {
        LabeledContent(action.title(quickWindow: settings.quickWindow)) {
            HStack(spacing: 6) {
                if model.refusedShortcuts.contains(action) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                        .help("macOS didn't accept these keys. Pick different ones.")
                        .accessibilityLabel("macOS didn't accept these keys")
                }
                ShortcutRecorder(combo: settings.shortcuts.combo(for: action)) { combo in
                    do {
                        if let combo { try settings.setShortcut(combo, for: action) } else { settings.clearShortcut(action) }
                        model.installShortcuts()
                        message = model.refusedShortcuts.contains(action)
                            ? "macOS didn't accept \(combo?.display ?? "those keys"). Pick different keys."
                            : nil
                    } catch ShortcutError.clash(let other) {
                        message = "\(combo?.display ?? "Those keys") already do \"\(other.title)\". Change that one first, or pick other keys."
                    } catch ShortcutError.needsModifier {
                        message = "Shortcuts that work from any app need ⌘, ⌥ or ⌃, or they'd fire while you type."
                    } catch {
                        message = "\(error)"
                    }
                }
            }
        }
    }
}

/// Click, then press the new keys. Esc cancels; Delete turns the shortcut off.
struct ShortcutRecorder: View {
    let combo: KeyCombo?
    let onChange: (KeyCombo?) -> Void
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? "Press keys…" : (combo?.display ?? "Off")) {
            recording ? stop() : start()
        }
        .frame(minWidth: 90)
        .help("Click, then press the new keys. Esc cancels, Delete turns it off.")
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            defer { stop() }
            if event.keyCode == KeyCode.escape && event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
                return nil
            }
            if event.keyCode == KeyCode.delete {
                onChange(nil)
                return nil
            }
            var mods: KeyCombo.Modifiers = []
            if event.modifierFlags.contains(.command) { mods.insert(.command) }
            if event.modifierFlags.contains(.option) { mods.insert(.option) }
            if event.modifierFlags.contains(.control) { mods.insert(.control) }
            if event.modifierFlags.contains(.shift) { mods.insert(.shift) }
            onChange(KeyCombo(keyCode: event.keyCode, modifiers: mods))
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}

private struct AnswerSettings: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var helper: HelperManager
    let ask: AskController
    let files: BridgeFiles?

    var body: some View {
        Form {
            Section {
                AnswersChecklistView(helper: helper, settings: settings, files: files)
                if helper.isRunning {
                    Button("Turn off answers") { helper.turnOff() }
                }
            }
            Section("Repos") {
                LabeledContent("Folder") {
                    HStack {
                        Text(settings.workspace).lineLimit(1).truncationMode(.middle)
                        Button("Choose…") { chooseFolder() }
                    }
                }
                LabeledContent("Refresh repos and pull requests at") {
                    HStack(spacing: 6) {
                        timePicker(0)
                        Text("and").foregroundStyle(.secondary)
                        timePicker(1)
                    }
                }
                Text("Twice a day while Tito is open; a time missed while it was closed runs when it opens. A Check also updates the repos first when the last refresh is more than an hour old.")
                    .font(Theme.small).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Stepper("Pipeline shows merged and closed PRs from the last \(settings.pipelineDays) days", value: $settings.pipelineDays, in: 1...90)
                Toggle("Show who opened each PR", isOn: $settings.showAuthors)
                Button("Refresh all now") { ask.refreshRepo(nil) }
            }
            ProviderSection(settings: settings, files: files)
        }
        .formStyle(.grouped)
    }


    /// One of the two refresh times, as a time picker.
    private func timePicker(_ index: Int) -> some View {
        DatePicker("", selection: Binding(
            get: { RefreshTimes.date(from: settings.refreshTimes.indices.contains(index) ? settings.refreshTimes[index] : RefreshTimes.defaults[index]) ?? Date() },
            set: { date in
                var times = settings.refreshTimes.count >= 2 ? settings.refreshTimes : RefreshTimes.defaults
                times[index] = RefreshTimes.string(from: date)
                settings.refreshTimes = times
            }), displayedComponents: .hourAndMinute)
            .labelsHidden()
            .fixedSize()
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: settings.workspace)
        panel.prompt = "Use this folder"
        if panel.runModal() == .OK, let url = panel.url { settings.workspace = url.path }
    }
}

private struct MeetingSettings: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var library: MeetingLibrary
    /// The meeting being recorded, which "Delete all" leaves alone.
    let liveID: () -> UUID?
    @State private var confirmDeleteAll = false
    @State private var audioTotal: (bytes: Int64, meetings: Int) = (0, 0)

    var body: some View {
        Form {
            Picker("Keep meetings", selection: $settings.keepDays) {
                Text("Forever").tag(0)
                Text("1 year").tag(365)
                Text("90 days").tag(90)
                Text("30 days").tag(30)
            }
            .onChange(of: settings.keepDays) { library.applyRetention(days: settings.keepDays) }
            Text("Meetings are kept on this Mac. Each one can be exported as Markdown, plain text or PDF from the main window.")
                .font(Theme.small).foregroundStyle(.secondary)
            Toggle("Write notes when a meeting ends", isOn: $settings.writeNotesAtEnd)
            Text("The whole transcript goes to your agent to write the summary, decisions and action items, shown in the meeting's Notes tab. Only with Claude (your subscription), which writes notes with no tools, so nothing said can make it read or send anything. With an API-key agent, notes are written only when you press Write notes. Meetings under about 50 words are skipped.")
                .font(Theme.small).foregroundStyle(.secondary)
            Picker("Keep meeting audio", selection: $settings.audioDays) {
                Text("Don't save audio").tag(AudioRetention.never)
                Text("7 days").tag(7)
                Text("30 days").tag(30)
                Text("90 days").tag(90)
                Text("Forever").tag(AudioRetention.forever)
            }
            .onChange(of: settings.audioDays) {
                library.applyAudioRetention(days: settings.audioDays, keep: liveID())
                audioTotal = library.audio?.total() ?? (0, 0)
            }
            Text("Audio lets a meeting be transcribed again later, when a part was missed. It stays on this Mac, about 30 MB per hour for each of Room and Call.")
                .font(Theme.small).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Text("Each meeting is also a folder in ~/Documents/Tito: its transcript and answers in transcript.md, and its audio while it's kept. Your other apps can read them there.")
                    .font(Theme.small).foregroundStyle(.secondary)
                if let root = library.audio?.root {
                    Button("Show in Finder") {
                        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(root)
                    }
                    .font(Theme.small)
                }
            }
            Text(audioTotal.meetings == 0 ? "No audio saved yet."
                 : "Saved now: \(ByteText.size(audioTotal.bytes)) across \(audioTotal.meetings) \(audioTotal.meetings == 1 ? "meeting" : "meetings").")
                .font(Theme.small)
                .onAppear { audioTotal = library.audio?.total() ?? (0, 0) }
            VStack(alignment: .leading, spacing: 6) {
                Text("Names Tito should know")
                TextEditor(text: $settings.names)
                    .font(Theme.small)
                    .frame(height: 90)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                Text("People, partners and products, one per line or separated by commas, for example Priya, Acme Corp, Postgres. They're used before repo names, up to 100 in all, from the next Start, and notes use them to spell people right.")
                    .font(Theme.small).foregroundStyle(.secondary)
            }
            Toggle("Show lines the microphone picked up from the call", isOn: $settings.showRepeats)
            Text("On the Mac's speakers, the microphone hears the call, and each Call line comes back as Room in slightly different words. Tito hides those repeats everywhere (transcripts, copies, exports and answers) but keeps them; turn this on to see them.")
                .font(Theme.small).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Fixes for future meetings")
                if settings.futureFixes.isEmpty {
                    Text("None yet. When you fix a word in a transcript, tick “Also fix in future meetings” to add it here.")
                        .font(Theme.small).foregroundStyle(.secondary)
                } else {
                    ForEach(settings.futureFixes, id: \.self) { fix in
                        HStack {
                            Text("“\(fix.from)” → “\(fix.to)”")
                            Spacer()
                            Button("Remove") { settings.futureFixes.removeAll { $0 == fix } }
                        }
                    }
                    Text("Tito changes these whole words in every new transcript, live and when transcribing again.")
                        .font(Theme.small).foregroundStyle(.secondary)
                }
            }
            Button("Delete all meetings…", role: .destructive) { confirmDeleteAll = true }
                .confirmationDialog("Delete all \(library.totalCount) meetings?", isPresented: $confirmDeleteAll) {
                    Button("Delete all", role: .destructive) {
                        library.deleteAll(except: liveID())
                    }
                } message: {
                    Text("Transcripts and answers are removed from this Mac. Exported files are kept.")
                }
        }
        .formStyle(.grouped)
    }
}
