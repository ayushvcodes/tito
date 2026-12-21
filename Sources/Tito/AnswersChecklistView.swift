import AppKit
import SwiftUI
import TitoCore

/// What answers and notes need, each checked live with its own fix (AnswersChecklist): Apple's
/// tools, Tito's helper, the agent's own checks, and the repos folder. Setup shows some of them
/// per step (`parts`) with the agent picker (`inlineAgent`); Settings › Answers shows them all.
///
/// The agent is a set of checks, one line each (21 Dec): for Claude Code on your plan, installed
/// and signed in; for an API key, the key, Node.js, pnpm, the connector and a test answer. Before,
/// Node.js and pnpm showed only as text inside one line, and "Saving and checking…" stayed after
/// the key was saved (clean-account test, 21 Dec).
///
/// The lines fold: a done one is a single row with its tick, the first one not done is open with
/// what to do and its button, and the rest show their title. When the open one is done it folds
/// and the next opens. Any line opens by hand.
struct AnswersChecklistView: View {
    enum Part: CaseIterable { case tools, helper, agent, repos }

    @ObservedObject var helper: HelperManager
    @ObservedObject var settings: AppSettings
    let files: BridgeFiles?
    var parts: [Part] = Part.allCases
    var inlineAgent = false
    @State private var key = ""
    @State private var problem: String?
    /// Lines opened or folded by hand, by title, until the open line changes by itself.
    @State private var manual: [String: Bool] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Re-read every 2 s: the helper writes what it learns in the background, and "hasn't
        // started" is a matter of time passing.
        TimelineView(.periodic(from: .now, by: 2)) { context in
            let providers = files?.providerStatuses() ?? [:]
            let list = helper.checklist(settings: settings, providers: providers, now: context.date)
            let lines = parts.flatMap { lines($0, in: list) }
            let auto = SetupProgress.openPart(lines).map { lines[$0].title }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.element.title) { index, line in
                    if index > 0 { Divider() }
                    if line.title == lines.first(where: { isAgentCheck($0, list) })?.title, inlineAgent {
                        agentPicker
                        Divider()
                    }
                    row(line, open: manual[line.title] ?? (line.title == auto)) {
                        if line.title == "API key" { keyField(providers[settings.provider], saved: line.state == .ok) }
                        if line.title == "Model" { modelPicker(providers[settings.provider]) }
                    }
                }
            }
            .onChange(of: auto) { _, _ in withAnimation(Theme.fold(reduceMotion)) { manual = [:] } }
        }
    }

    private func lines(_ part: Part, in list: AnswersChecklist) -> [AnswersChecklist.Line] {
        switch part {
        case .tools: [list.tools]
        case .helper: [list.helper]
        case .agent: list.agentChecks
        case .repos: [list.repos]
        }
    }

    private func isAgentCheck(_ line: AnswersChecklist.Line, _ list: AnswersChecklist) -> Bool {
        list.agentChecks.contains { $0.title == line.title }
    }

    private func row(_ line: AnswersChecklist.Line, open: Bool, @ViewBuilder extra: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(Theme.fold(reduceMotion)) { manual[line.title] = !open }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    mark(line.state)
                    Text(line.title).font(Theme.bodyStrong)
                    if !open {
                        Text(line.detail).font(Theme.small).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(Theme.small).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(line.title), \(open ? "open" : "folded")")
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    Text(line.detail).font(Theme.small).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    extra()
                    if !line.fixes.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(Array(line.fixes.enumerated()), id: \.offset) { index, fix in
                                if index == 0 {
                                    Button(fix.label) { run(fix) }.buttonStyle(.borderedProminent)
                                } else {
                                    Button(fix.label) { run(fix) }
                                }
                            }
                        }
                        .controlSize(.small)
                        .padding(.top, 2)
                    }
                }
                .padding(.leading, 28)
                .transition(.opacity)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func mark(_ state: AnswersChecklist.State) -> some View {
        Group {
            switch state {
            case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                .accessibilityLabel("Done")
            case .todo: Image(systemName: "circle").foregroundStyle(.secondary)
                .accessibilityLabel("To do")
            case .working: ProgressView().controlSize(.small)
                .accessibilityLabel("Working")
            case .problem: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.warning)
                .accessibilityLabel("Needs attention")
            }
        }
        .frame(width: 18)
    }

    /// Which agent writes notes and answers: the same choice as Settings › Answers.
    private var agentPicker: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "sparkles").foregroundStyle(.secondary).frame(width: 18)
            Text("Your AI").font(Theme.bodyStrong)
            Picker("Agent", selection: $settings.provider) {
                ForEach(Provider.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .labelsHidden()
            .fixedSize()
            .onChange(of: settings.provider) { _, next in
                key = ""
                problem = nil
                manual = [:]
                if !(Provider(rawValue: next)?.isSubscription ?? true) { try? files?.checkProvider(next) }
            }
            Spacer(minLength: 0)
            SettingsLink { Text("Models in Settings") }.buttonStyle(.link).font(Theme.small)
        }
        .padding(.vertical, 8)
    }

    /// Inside the Model line, for an agent with no default: one model for answers and the index
    /// both, from the agent's own list (Settings › Answers can set them apart).
    @ViewBuilder private func modelPicker(_ known: ProviderStatus?) -> some View {
        let models = known?.models ?? []
        if !models.isEmpty {
            Picker("Model", selection: Binding(
                get: { settings.askModel },
                set: { settings.askModel = $0; settings.indexModel = $0 })) {
                if settings.askModel.isEmpty { Text("Choose a model").tag("") }
                ForEach(models, id: \.id) { Text($0.name).tag($0.id) }
                if !settings.askModel.isEmpty, !models.contains(where: { $0.id == settings.askModel }) {
                    Text(settings.askModel).tag(settings.askModel)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 320)
        }
    }

    /// Inside the API key line: the field to paste it, or, once saved, to replace it.
    private func keyField(_ known: ProviderStatus?, saved: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                SecureField(saved ? "Paste a new key to replace it" : "Paste your \(known?.keyName ?? "API key")", text: $key)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 300)
                    .onSubmit(saveKey)
                Button("Save", action: saveKey).disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                if let link = known?.keyURL, let url = SafeLinks.https(link) { Link("Get a key", destination: url) }
            }
            if let problem { Text(problem).font(Theme.small).foregroundStyle(.secondary) }
        }
    }

    /// Hands the key to the helper. The line turns to "Saved in your Keychain" when the helper
    /// has saved it, and Answers shows "Checking…" while it tests it: no message of its own.
    private func saveKey() {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try files?.saveKey(trimmed, for: settings.provider)
            problem = nil
        } catch {
            problem = "Couldn't hand the key to Tito's helper: \(error.localizedDescription)"
        }
        key = ""
    }

    private func run(_ fix: AnswersChecklist.Fix) {
        if fix == .checkAgent { try? files?.checkProvider(settings.provider); return }
        guard fix == .chooseFolder else { return helper.perform(fix) }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: settings.workspace)
        panel.prompt = "Use this folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.workspace = url.path
        try? files?.checkRepos()
    }
}
