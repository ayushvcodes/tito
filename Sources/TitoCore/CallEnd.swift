import Foundation

/// An app using audio right now, as Core Audio reports it.
public struct AudioApp: Sendable, Equatable {
    public let bundleID: String
    public let pid: Int32
    public let usesMicrophone: Bool
    public let playsSound: Bool

    public init(bundleID: String, pid: Int32, usesMicrophone: Bool, playsSound: Bool) {
        self.bundleID = bundleID
        self.pid = pid
        self.usesMicrophone = usesMicrophone
        self.playsSound = playsSound
    }
}

/// Whether a call is on, from which apps use the microphone and play sound.
///
/// Why: Tito kept listening 52 minutes after a call ended (2 Dec), and picked up a video. A
/// calling app holds the microphone for the whole call and lets go when it ends. A call is on
/// while any app other than Tito uses the microphone, or a calling app plays sound (so a muted
/// call still counts). A browser playing sound doesn't count: that's as likely a video as Meet.
public enum CallSignal {
    /// Apps made for calls, by bundle ID prefix (their helper processes share the prefix).
    public static let callApps: [String: String] = [
        "us.zoom": "Zoom",
        "com.tinyspeck.slackmacgap": "Slack",
        "com.microsoft.teams": "Microsoft Teams",
        "com.apple.FaceTime": "FaceTime",
        "com.cisco.webex": "Webex",
        "com.webex": "Webex",
        "com.hnc.Discord": "Discord",
    ]

    /// Apple apps that do carry calls. Every other Apple process is left out.
    static let appleCallers = ["com.apple.FaceTime", "com.apple.Safari", "com.apple.WebKit"]

    /// True for macOS's own processes that use the microphone without being a call: Apple's
    /// speech engine (com.apple.CoreSpeech), Siri, dictation.
    ///
    /// Why (4 Dec): Tito's own transcription runs in Apple's speech process, not in Tito, and holds
    /// the microphone while Tito listens. It counted as a call that never ended, so no "still
    /// listening" reminder ever came. Every audio log from 1 to 4 Dec named CoreSpeech as the call
    /// 78 times and Zoom once; Meet in Chrome never registered, because CoreSpeech came first.
    static func isSystemListener(_ bundleID: String) -> Bool {
        bundleID.hasPrefix("com.apple.") && !appleCallers.contains { bundleID.hasPrefix($0) }
    }

    /// The call app's name when a call is on, else nil.
    public static func call(in apps: [AudioApp], ownPID: Int32) -> String? {
        let others = apps.filter { $0.pid != ownPID && !isSystemListener($0.bundleID) }
        if let app = others.first(where: { $0.usesMicrophone }) { return name(app.bundleID) }
        if let app = others.first(where: { $0.playsSound && isCallApp($0.bundleID) }) { return name(app.bundleID) }
        return nil
    }

    static func isCallApp(_ bundleID: String) -> Bool {
        callApps.keys.contains { bundleID.hasPrefix($0) }
    }

    /// A readable name: "Slack", "Google Chrome" for com.google.Chrome.helper, else the bundle ID.
    public static func name(_ bundleID: String) -> String {
        if let known = callApps.first(where: { bundleID.hasPrefix($0.key) }) { return known.value }
        let browsers = ["com.google.Chrome": "Google Chrome", "com.apple.Safari": "Safari", "com.apple.WebKit": "Safari",
                        "company.thebrowser": "Arc", "com.microsoft.edgemac": "Microsoft Edge",
                        "org.mozilla.firefox": "Firefox", "com.brave.Browser": "Brave"]
        return browsers.first(where: { bundleID.hasPrefix($0.key) })?.value ?? bundleID
    }
}

/// When Tito reminds you it's still listening. A step each poll; pure, so it's tested.
///
/// Tito never stops by itself: a wrong guess (Meet in Chrome letting go of the microphone while
/// you're muted) must cost a notification, not a recording (2 Dec). Two kinds of reminder:
/// - The call app let go of the microphone: first a minute later, then every 5 minutes, until a
///   call is on again or you stop.
/// - No call, and no speech heard for 10 minutes (an in-person meeting left running): then every
///   5 minutes while it stays quiet.
/// Never while a call is on.
public struct ListeningReminders: Sendable, Equatable {
    public enum Reminder: Sendable, Equatable {
        /// The call in this app ended this many whole minutes ago.
        case callEnded(app: String, minutes: Int)
        /// Nothing heard for this many whole minutes.
        case silent(minutes: Int)
    }

    public static let afterCall: TimeInterval = 60
    public static let afterSilence: TimeInterval = 600
    public static let every: TimeInterval = 300

    /// The call app whose call ended, and when; nil while a call is on or none has ended.
    public private(set) var ended: (app: String, at: Date)? = nil
    private var lastReminder: Date?

    public init() {}

    public static func == (a: Self, b: Self) -> Bool {
        a.ended?.app == b.ended?.app && a.ended?.at == b.ended?.at && a.lastReminder == b.lastReminder
    }

    /// `call`: the app on a call now, or nil. `lastSpeech`: when the transcript last gained a
    /// line (or listening began). Returns a reminder to show now, or nil.
    public mutating func update(call: String?, previousCall: String?, lastSpeech: Date, now: Date) -> Reminder? {
        if call != nil {
            ended = nil
            lastReminder = nil
            return nil
        }
        if let app = previousCall { ended = (app, now) }
        if let ended {
            let since = now.timeIntervalSince(ended.at)
            guard since >= Self.afterCall, due(now) else { return nil }
            lastReminder = now
            return .callEnded(app: ended.app, minutes: Int(since / 60))
        }
        let quiet = now.timeIntervalSince(lastSpeech)
        guard quiet >= Self.afterSilence else {
            lastReminder = nil
            return nil
        }
        guard due(now) else { return nil }
        lastReminder = now
        return .silent(minutes: Int(quiet / 60))
    }

    private func due(_ now: Date) -> Bool {
        lastReminder.map { now.timeIntervalSince($0) >= Self.every } ?? true
    }
}

extension MeetingRecord {
    /// Ends the meeting after line `index`: later lines go, answers asked after it go, and the
    /// length becomes the end of that line. Nil when the index doesn't exist.
    public func ended(afterLine index: Int) -> MeetingRecord? {
        guard lines.indices.contains(index) else { return nil }
        let end = lines[index].end
        var record = self
        record.lines = Array(lines[...index])
        record.answers = answers.filter { $0.askedAt <= end }
        record.duration = min(duration, end)
        return record
    }
}
