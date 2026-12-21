import Foundation

/// Whether macOS has Tito's helper registered as a background item.
public enum HelperRegistration: Sendable, Equatable {
    case off
    case on
    /// Registered, but the user still has to allow it in System Settings.
    case needsApproval
    /// macOS refused to register it (for example an unsigned build).
    case unavailable(String)
}

/// What the app tells you about answers, in plain words. Every state Tito's helper can
/// be in has one headline, an optional detail line, and at most one thing to do about it.
/// The word "bridge" never appears: you see what it does for you, not what it's called.
public struct HelperSummary: Sendable, Equatable {
    public enum Tone: Sendable { case good, working, problem, off }

    public enum Action: Sendable, Equatable {
        case turnOn
        case openLoginItems
        case installClaude
        case signInClaude
        case showInstallerInFinder
        case copyTerminalCommand

        public var label: String {
            switch self {
            case .turnOn: "Turn on answers"
            case .openLoginItems: "Open System Settings"
            case .installClaude: "Get Claude Code"
            case .signInClaude: "How to sign in"
            case .showInstallerInFinder: "Show the installer in Finder"
            case .copyTerminalCommand: "Copy the command"
            }
        }
    }

    public let headline: String
    public let detail: String?
    public let tone: Tone
    public let action: Action?

    public static func describe(registration: HelperRegistration, status: BridgeStatus?, now: Date) -> HelperSummary {
        if let status, status.isAlive(now: now) {
            return running(status)
        }
        switch registration {
        case .off:
            return HelperSummary(
                headline: "Answers are off",
                detail: "Turn on answers to ask about your meeting. Transcription works either way.",
                tone: .off, action: .turnOn)
        case .needsApproval:
            return HelperSummary(
                headline: "Allow Tito in System Settings",
                detail: "macOS needs your OK to run Tito's helper: General > Login Items & Extensions, then turn on Tito.",
                tone: .problem, action: .openLoginItems)
        case .unavailable:
            return HelperSummary(
                headline: "Answers need one more step",
                // macOS's own error (`_ reason`) is in Diagnostics, not here (7 Dec): it read as
                // something broken rather than one step to do.
                detail: "macOS doesn't let Tito install its helper by itself, so you run its installer once: show it in Finder and double-click \"Install Tito helper\". After that it runs in the background and starts when you log in.",
                tone: .problem, action: .showInstallerInFinder)
        case .on:
            return HelperSummary(
                headline: "Starting Tito's helper…",
                detail: "This takes a few seconds.",
                tone: .working, action: nil)
        }
    }

    private static func running(_ status: BridgeStatus) -> HelperSummary {
        switch status.claude {
        case .missing:
            return HelperSummary(
                headline: "To answer questions, Tito needs Claude Code on this Mac",
                detail: "Install Claude Code, sign in once, and Tito picks it up by itself.",
                tone: .problem, action: .installClaude)
        case .signedOut:
            return HelperSummary(
                headline: "Claude Code is signed out",
                detail: "Open Terminal, run claude, and sign in. Tito picks it up by itself.",
                tone: .problem, action: .signInClaude)
        default:
            break
        }
        if let progress = status.indexing {
            let fetching = progress.hasPrefix("fetching ")
            let numbers = (fetching ? String(progress.dropFirst("fetching ".count)) : progress).split(separator: "/")
            let count = numbers.count == 2 ? "\(numbers[0]) of \(numbers[1])" : progress
            return HelperSummary(
                headline: "Getting ready · \(fetching ? "updating" : "reading") repos (\(count))",
                detail: "Questions work already, using what's ready.",
                tone: .working, action: nil)
        }
        var detail: String?
        if let repos = status.repoCount {
            detail = "\(repos) repos"
            if let at = status.indexUpdatedAt {
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "h:mm a"
                detail! += ", checked \(f.string(from: Date(timeIntervalSince1970: at)))"
            }
        }
        return HelperSummary(headline: "Ready to answer", detail: detail, tone: .good, action: nil)
    }
}
