import AppKit
import SwiftUI
import TitoCore

/// Settings › Answers › Answer with: which agent answers, its API key, and its models.
/// Keys go to the helper, which keeps them in the macOS Keychain; this view never stores one
/// and only learns whether one is saved (Bridge/agents.json).
struct ProviderSection: View {
    @ObservedObject var settings: AppSettings
    let files: BridgeFiles?
    @State private var statuses: [String: ProviderStatus] = [:]
    @State private var key = ""
    @State private var message: String?

    private var provider: Provider { Provider(rawValue: settings.provider) ?? .claudeSubscription }
    private var status: ProviderStatus? { statuses[settings.provider] }

    var body: some View {
        Section("Answer with") {
            Picker("Agent", selection: $settings.provider) {
                ForEach(Provider.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .onChange(of: settings.provider) { key = ""; message = nil; check() }

            if provider.isSubscription {
                Text("Runs your installed Claude Code, unmodified, signed in with your Claude plan. Anthropic hasn't said whether apps like Tito may use a Claude subscription this way; an Anthropic API key has no such question.")
                    .font(Theme.small).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                keyRow
                statusRow
            }
            modelPickers
            if let readOnly = status?.readOnly {
                Text("Read-only through \(readOnly). Every agent also runs inside a macOS sandbox that blocks writing to your files.")
                    .font(Theme.small).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if provider.isSubscription {
                Text("Read-only through Claude Code's own settings, inside a macOS sandbox that blocks writing to your files.")
                    .font(Theme.small).foregroundStyle(.secondary)
            }
        }
        .onAppear(perform: reload)
        .task {
            // The helper writes what it learns in the background: check every few seconds.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                reload()
            }
        }
    }

    @ViewBuilder private var keyRow: some View {
        let name = status?.keyName ?? "API key"
        LabeledContent(name) {
            HStack {
                SecureField(status?.keySet == true ? "Saved. Paste a new one to replace it" : "Paste your key", text: $key)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 220)
                    .onSubmit(save)
                Button("Save", action: save).disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        HStack(spacing: Theme.s3) {
            Text(status?.keySet == true ? "Key saved in your Keychain." : "No key saved yet.")
                .font(Theme.small).foregroundStyle(.secondary)
            if let link = status?.keyURL, let url = SafeLinks.https(link) {
                Link("Get a key", destination: url).font(Theme.small)
            }
            if status?.keySet == true {
                Button("Remove key") { key = ""; send(""); message = "Key removed." }
                    .buttonStyle(.link).font(Theme.small)
            }
        }
        if let message { Text(message).font(Theme.small).foregroundStyle(.secondary) }
    }

    @ViewBuilder private var statusRow: some View {
        if let problem = status?.installProblem {
            WarningRow(text: problem)
        } else if let problem = status?.problem, status?.ready != true {
            WarningRow(text: problem, action: ("Try again", check))
        } else if status?.ready == true {
            Text("Ready.").font(Theme.small).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var modelPickers: some View {
        let models = provider.isSubscription
            ? Provider.claudeCodeModels.map { ProviderStatus.Model(id: $0.id, name: $0.name) }
            : (status?.models ?? [])
        if models.isEmpty, !provider.isSubscription {
            HStack {
                Text("Models appear once Tito has started this agent.").font(Theme.small).foregroundStyle(.secondary)
                Button("Check now", action: check).font(Theme.small)
            }
        } else {
            picker("For answers in meetings", selection: $settings.askModel, models: models)
            picker("For the repo index", selection: $settings.indexModel, models: models)
        }
    }

    private func picker(_ title: String, selection: Binding<String>, models: [ProviderStatus.Model]) -> some View {
        Picker(title, selection: selection) {
            // OpenRouter has no default: OpenCode's own default model isn't on OpenRouter.
            if !provider.isSubscription, provider != .openrouter { Text("The agent's default").tag("") }
            if provider == .openrouter, selection.wrappedValue.isEmpty { Text("Choose a model").tag("") }
            ForEach(models, id: \.id) { Text($0.name).tag($0.id) }
            if !selection.wrappedValue.isEmpty, !models.contains(where: { $0.id == selection.wrappedValue }) {
                Text(selection.wrappedValue).tag(selection.wrappedValue)
            }
        }
    }

    private func reload() {
        statuses = files?.providerStatuses() ?? [:]
    }

    private func save() {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        send(trimmed)
        key = ""
        message = "Saving and checking…"
    }

    private func send(_ value: String) {
        do {
            try files?.saveKey(value, for: settings.provider)
        } catch {
            message = "Couldn't hand the key to Tito's helper: \(error.localizedDescription)"
        }
    }

    private func check() {
        guard !provider.isSubscription else { return }
        try? files?.checkProvider(settings.provider)
    }
}
