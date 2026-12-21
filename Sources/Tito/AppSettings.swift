import AppKit
import TitoCore
import Foundation

/// Everything you can change in Settings, kept in UserDefaults. The parts the helper needs
/// (repos folder, models, refresh interval) are also written to Bridge/config.json.
@MainActor
final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard
    private let files: BridgeFiles?

    @Published var hideFromScreenShare: Bool { didSet { defaults.set(hideFromScreenShare, forKey: "hideFromScreenShare") } }
    @Published var quickWindow: Double { didSet { defaults.set(quickWindow, forKey: "quickWindow") } }
    @Published var keepDays: Int { didSet { defaults.set(keepDays, forKey: "keepDays") } }
    /// Setup has been shown and left (finished or not), so it doesn't open by itself again; the
    /// sidebar's "Finish setting up" and Help › Set up Tito again… reopen it where it stands.
    @Published var onboardingDone: Bool { didSet { defaults.set(onboardingDone, forKey: "onboardingDone") } }
    /// Setup's audio steps heard something (21 Dec), so a reopened wizard ticks them instead of
    /// asking again. macOS has no way to ask whether call audio is allowed, only to try it.
    @Published var setupHeardRoom: Bool { didSet { defaults.set(setupHeardRoom, forKey: "setupHeardRoom") } }
    @Published var setupHeardCall: Bool { didSet { defaults.set(setupHeardCall, forKey: "setupHeardCall") } }
    @Published var workspace: String { didSet { defaults.set(workspace, forKey: "workspace"); writeHelperConfig() } }
    @Published var askModel: String { didSet { defaults.set(askModel, forKey: "askModel"); writeHelperConfig() } }
    @Published var indexModel: String { didSet { defaults.set(indexModel, forKey: "indexModel"); writeHelperConfig() } }
    /// When the helper refreshes the repo index and the pull requests, "HH:MM", twice a day (7 Dec;
    /// it was every 30 and every 10 minutes while Tito was open).
    @Published var refreshTimes: [String] { didSet { defaults.set(refreshTimes, forKey: "refreshTimes"); writeHelperConfig() } }
    /// How far back the pipeline shows merged and closed PRs (a rolling window).
    @Published var pipelineDays: Int { didSet { defaults.set(pipelineDays, forKey: "pipelineDays"); writeHelperConfig() } }
    @Published var showAuthors: Bool { didSet { defaults.set(showAuthors, forKey: "showAuthors") } }
    @Published var showBotPRs: Bool { didSet { defaults.set(showBotPRs, forKey: "showBotPRs") } }
    /// Apple's voice processing on the mic: removes what the Mac plays (the call on speakers).
    @Published var echoCancellation: Bool { didSet { defaults.set(echoCancellation, forKey: "echoCancellation") } }
    /// Tito's own boost for each stream: 1 (off), 2 (+6 dB) or 4 (+12 dB).
    @Published var roomBoost: Double { didSet { defaults.set(roomBoost, forKey: "roomBoost") } }
    @Published var callBoost: Double { didSet { defaults.set(callBoost, forKey: "callBoost") } }
    /// Days to keep each meeting's audio: 0 doesn't save it, -1 keeps it (see AudioRetention).
    @Published var audioDays: Int { didSet { defaults.set(audioDays, forKey: "audioDays") } }
    /// Names the speech engine should know, one per line: people, partners, products.
    @Published var names: String { didSet { defaults.set(names, forKey: "names") } }
    @Published private(set) var shortcuts: ShortcutSet
    /// Fixes ticked "Also fix in future meetings", applied to every new transcript as whole words.
    @Published var futureFixes: [FutureFix] {
        didSet { defaults.set(try? JSONEncoder().encode(futureFixes), forKey: "futureFixes") }
    }
    /// Which agent answers (TitoCore Provider). Switching brings back that provider's models.
    @Published var provider: String {
        didSet {
            guard provider != oldValue else { return }
            defaults.set(provider, forKey: "provider")
            let saved = modelsByProvider[provider] ?? [:]
            let fallback = Provider(rawValue: provider)?.isSubscription == true ? "sonnet" : ""
            askModel = saved["ask"] ?? fallback
            indexModel = saved["index"] ?? fallback
            writeHelperConfig()
        }
    }
    /// The models chosen for each provider, so switching back restores them.
    private var modelsByProvider: [String: [String: String]] {
        get { defaults.dictionary(forKey: "modelsByProvider") as? [String: [String: String]] ?? [:] }
        set { defaults.set(newValue, forKey: "modelsByProvider") }
    }
    private func rememberModels() {
        var all = modelsByProvider
        all[provider] = ["ask": askModel, "index": indexModel]
        modelsByProvider = all
    }
    /// Show Room lines that repeat the call (the mic hearing the speakers). Off by default.
    @Published var showRepeats: Bool { didSet { defaults.set(showRepeats, forKey: "showRepeats") } }
    /// Write notes by themselves when a meeting ends (10 Dec): the whole transcript goes to the
    /// agent then. On by default.
    @Published var writeNotesAtEnd: Bool { didSet { defaults.set(writeNotesAtEnd, forKey: "writeNotesAtEnd") } }
    /// Start listening by itself when a call app takes the microphone. Off by default.
    @Published var startOnCall: Bool { didSet { defaults.set(startOnCall, forKey: "startOnCall") } }
    /// "system", "light" or "dark", for every Tito window, meeting size included.
    @Published var appearance: String { didSet { defaults.set(appearance, forKey: "appearance"); AppAppearance.apply(appearance) } }

    init(files: BridgeFiles?) {
        self.files = files
        defaults.register(defaults: [
            "hideFromScreenShare": true, "quickWindow": AskBuilder.quickWindow, "keepDays": 0,
            "askModel": "sonnet", "indexModel": "sonnet", "refreshTimes": RefreshTimes.defaults,
            "pipelineDays": 14, "showAuthors": true, "showBotPRs": false, "echoCancellation": true, "roomBoost": 1.0, "callBoost": 1.0,
            "audioDays": AudioRetention.defaultDays, "names": "", "appearance": "system",
            // ~/Developer, where Apple's tools put code; onboarding asks for the real folder.
            "workspace": BridgeFiles.realHome + "/Developer",
        ])
        hideFromScreenShare = defaults.bool(forKey: "hideFromScreenShare")
        quickWindow = defaults.double(forKey: "quickWindow")
        keepDays = defaults.integer(forKey: "keepDays")
        onboardingDone = defaults.bool(forKey: "onboardingDone")
        // Before 21 Dec, finishing setup meant its audio steps had passed or been skipped on
        // purpose: count them as done rather than ask again.
        let setUpBefore = defaults.bool(forKey: "onboardingDone")
        setupHeardRoom = defaults.object(forKey: "setupHeardRoom") == nil ? setUpBefore : defaults.bool(forKey: "setupHeardRoom")
        setupHeardCall = defaults.object(forKey: "setupHeardCall") == nil ? setUpBefore : defaults.bool(forKey: "setupHeardCall")
        workspace = defaults.string(forKey: "workspace") ?? ""
        askModel = defaults.string(forKey: "askModel") ?? "sonnet"
        indexModel = defaults.string(forKey: "indexModel") ?? "sonnet"
        refreshTimes = defaults.stringArray(forKey: "refreshTimes") ?? RefreshTimes.defaults
        pipelineDays = defaults.integer(forKey: "pipelineDays")
        showAuthors = defaults.bool(forKey: "showAuthors")
        roomBoost = defaults.double(forKey: "roomBoost")
        callBoost = defaults.double(forKey: "callBoost")
        audioDays = defaults.integer(forKey: "audioDays")
        names = defaults.string(forKey: "names") ?? ""
        echoCancellation = defaults.bool(forKey: "echoCancellation")
        showBotPRs = defaults.bool(forKey: "showBotPRs")
        appearance = defaults.string(forKey: "appearance") ?? "system"
        startOnCall = defaults.bool(forKey: "startOnCall")
        writeNotesAtEnd = defaults.object(forKey: "writeNotesAtEnd") as? Bool ?? true
        // A new install answers with Claude and an Anthropic API key (0.1 leads with it, decided
        // 4 Dec); anyone who picked an agent keeps theirs.
        provider = defaults.string(forKey: "provider") ?? Provider.claude.rawValue
        showRepeats = defaults.bool(forKey: "showRepeats")
        futureFixes = defaults.data(forKey: "futureFixes").flatMap { try? JSONDecoder().decode([FutureFix].self, from: $0) } ?? []
        if let data = defaults.data(forKey: "shortcuts"), let saved = try? JSONDecoder().decode(ShortcutSet.self, from: data) {
            shortcuts = saved
        } else {
            shortcuts = ShortcutSet()
        }
        writeHelperConfig()
    }

    func setShortcut(_ combo: KeyCombo, for action: ShortcutAction) throws {
        var updated = shortcuts
        try updated.set(combo, for: action)
        saveShortcuts(updated)
    }

    func clearShortcut(_ action: ShortcutAction) {
        var updated = shortcuts
        updated.clear(action)
        saveShortcuts(updated)
    }

    func restoreShortcuts() {
        var updated = shortcuts
        updated.restoreDefaults()
        saveShortcuts(updated)
    }

    private func saveShortcuts(_ set: ShortcutSet) {
        shortcuts = set
        if let data = try? JSONEncoder().encode(set) { defaults.set(data, forKey: "shortcuts") }
    }

    private func writeHelperConfig() {
        struct Config: Encodable {
            let workspace: String; let askModel: String; let indexModel: String; let refreshTimes: [String]; let pipelineDays: Int
            let provider: String
        }
        rememberModels()
        try? files?.write(Config(workspace: workspace, askModel: askModel, indexModel: indexModel,
                                 refreshTimes: refreshTimes, pipelineDays: pipelineDays, provider: provider), to: files!.config)
    }
}

/// Light or dark for the whole app. "system" follows macOS.
enum AppAppearance {
    static func apply(_ choice: String) {
        NSApp?.appearance = switch choice {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
    }
}
