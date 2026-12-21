import AppKit
import TitoCore
import Foundation
import ServiceManagement

/// Tito's helper: the bundled Python script that reads your code with Claude Code.
/// macOS runs it as a background item, outside the app's sandbox, once you've installed it
/// with "Install Tito helper". The app tells you what it's doing in plain words.
@MainActor
final class HelperManager: ObservableObject {
    /// Always unavailable: macOS doesn't let a sandboxed app register a background item that
    /// runs outside the sandbox (tested 9 Dec with signed test apps; every one refused,
    /// SMAppServiceErrorDomain 1, whatever its signature). So the helper is installed by
    /// "Install Tito helper", which you run once, and it removes itself when Tito is deleted.
    @Published private(set) var registration: HelperRegistration = .unavailable(
        "macOS doesn't let a sandboxed app start a helper that runs outside its sandbox")
    @Published private(set) var status: BridgeStatus?
    @Published private(set) var summary = HelperSummary.describe(
        registration: .unavailable(""), status: nil, now: Date())
    /// What the helper's installer last found (Apple's tools, when, from which Tito).
    @Published private(set) var install: InstallCheck?

    private let files: BridgeFiles?
    private var task: Task<Void, Never>?

    init(files: BridgeFiles?) {
        self.files = files
        task = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self else { return }
                // Publish only real changes: the helper's heartbeat time changes every beat, and
                // republishing it redrew every view watching the helper every 2 s (26 Nov review).
                let read = self.files?.bridgeStatus()
                self.alive = read?.isAlive(now: Date()) == true
                if !Self.sameExceptBeat(read, self.status) { self.status = read }
                let check = self.files?.installCheck()
                if check != self.install { self.install = check }
                if tick % 15 == 0 { self.beat() }
                let next = HelperSummary.describe(registration: self.registration, status: read, now: Date())
                if next != self.summary { self.summary = next }
                tick += 1
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    /// Whether two statuses differ only in their heartbeat time.
    static func sameExceptBeat(_ a: BridgeStatus?, _ b: BridgeStatus?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return a.pid == b.pid && a.indexing == b.indexing && a.indexUpdatedAt == b.indexUpdatedAt
            && a.claude == b.claude && a.repoCount == b.repoCount && a.lastError == b.lastError
            && a.app == b.app && a.repos == b.repos
    }

    /// From the latest read, not the published status (which keeps an older heartbeat time).
    private var alive = false

    var isReady: Bool { summary.tone == .good || summary.tone == .working && alive }

    /// The command for running the helper by hand, if macOS won't run it in the background.
    var terminalCommand: String {
        "\"\(Bundle.main.bundlePath)/Contents/Resources/bridge/run.sh\""
    }

    /// Answers on: show the installer, the one way the helper can be installed (see `registration`).
    func turnOn() {
        showInstallerInFinder()
        refreshSummary()
    }

    /// Answers off: the helper takes away its own background item and stops (removal.py). The
    /// sandboxed app can't touch ~/Library/LaunchAgents itself. Working files are kept.
    func turnOff() {
        try? files?.uninstall(removeData: false)
    }

    /// Whether the helper is running now (its heartbeat is recent).
    var isRunning: Bool { alive }

    func perform(_ action: HelperSummary.Action) {
        switch action {
        case .turnOn: turnOn()
        case .openLoginItems: SMAppService.openSystemSettingsLoginItems()
        case .installClaude: NSWorkspace.shared.open(URL(string: "https://claude.com/claude-code")!)
        case .signInClaude: NSWorkspace.shared.open(URL(string: "https://docs.claude.com/en/docs/claude-code/setup")!)
        case .showInstallerInFinder: showInstallerInFinder()
        case .copyTerminalCommand:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(terminalCommand, forType: .string)
        }
    }

    // MARK: - Setup's Answers checklist

    /// When the helper was last installed: the installer's run (when it found Apple's tools).
    var startedAt: Date? {
        install?.tools == true ? install.map { Date(timeIntervalSince1970: $0.at) } : nil
    }

    func checklist(settings: AppSettings, providers: [String: ProviderStatus], now: Date = Date()) -> AnswersChecklist {
        let provider = Provider(rawValue: settings.provider) ?? .claudeSubscription
        let known = providers[settings.provider]
        let agent = AnswersChecklist.Agent(label: provider.label, isSubscription: provider.isSubscription,
                                           keySet: known?.keySet, installProblem: known?.installProblem,
                                           installNeeds: known?.installNeeds, requirements: known?.requirements,
                                           checking: known?.checking ?? false, ready: known?.ready, problem: known?.problem,
                                           model: Self.model(settings: settings, known: known))
        return AnswersChecklist.make(
            registration: registration, status: files?.bridgeStatus(), install: install, startedAt: startedAt,
            agent: agent, appPath: Bundle.main.bundlePath, lastError: files?.helperLastError(),
            workspace: settings.workspace, home: BridgeFiles.realHome, now: now)
    }

    /// For an agent with no default model (OpenRouter): the one picked for both answers and the
    /// index, by name, or none yet. Nil for an agent that needs none.
    static func model(settings: AppSettings, known: ProviderStatus?) -> AnswersChecklist.Agent.Model? {
        guard known?.requireModel == true else { return nil }
        let prefix = known?.modelPrefix ?? ""
        let ask = settings.askModel, index = settings.indexModel
        guard !ask.isEmpty, ask.hasPrefix(prefix), !index.isEmpty, index.hasPrefix(prefix) else { return AnswersChecklist.Agent.Model.none }
        return .picked(known?.models?.first { $0.id == ask }?.name ?? ask)
    }

    /// Every fix except choosing a folder, which needs the view's open panel, and checking the
    /// agent, which needs the chosen one (AnswersChecklistView).
    func perform(_ fix: AnswersChecklist.Fix) {
        switch fix {
        case .turnOn: turnOn()
        case .showInstaller: showInstallerInFinder()
        case .openLoginItems: SMAppService.openSystemSettingsLoginItems()
        case .allowRepoAccess: try? files?.checkRepos()
        case .openFilesAndFolders:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
        case .installClaude: perform(HelperSummary.Action.installClaude)
        case .signInClaude: perform(HelperSummary.Action.signInClaude)
        case .downloadNode: if let url = URL(string: AnswersChecklist.nodeInstaller) { NSWorkspace.shared.open(url) }
        case .copyPnpmCommand:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(AnswersChecklist.pnpmInstall, forType: .string)
        case .pnpmOtherWays: if let url = URL(string: AnswersChecklist.pnpmPage) { NSWorkspace.shared.open(url) }
        case .chooseFolder, .checkAgent: break
        }
    }

    /// The sandbox won't let Tito run scripts or install background items itself, but it
    /// may show a file in Finder. Double-clicking the installer there installs the helper as
    /// your own background item, once.
    func showInstallerInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([bridgeFile("Install Tito helper.command")])
    }

    func showUninstallerInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([bridgeFile("Uninstall Tito helper.command")])
    }

    func showTerminalStarterInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([bridgeFile("Start Tito helper.command")])
    }

    /// Contents/Resources/Helper: only the three commands, each running the real one in bridge/
    /// (scripts/build.sh). Finder used to open bridge/ itself, among a dozen Python files.
    private func bridgeFile(_ name: String) -> URL {
        URL(fileURLWithPath: Bundle.main.bundlePath + "/Contents/Resources/Helper/" + name)
    }

    private func refreshSummary() {
        summary = HelperSummary.describe(registration: registration, status: status, now: Date())
    }

    /// Tells the helper Tito is open, so it keeps the index fresh only while you use Tito.
    private func beat() {
        struct Beat: Encodable { let at: Double }
        try? files?.write(Beat(at: Date().timeIntervalSince1970), to: files!.appBeat)
    }
}
