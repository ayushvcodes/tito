import Foundation

/// Which of the audio buffers Core Audio hands the call-audio callback is the call.
///
/// Why this exists: Tito's capture device is the speakers plus Tito's tap. When echo
/// cancellation is on, macOS switches on a hidden 6-channel input on the MacBook speakers (its
/// own echo reference), so the callback gets two buffers: that one and the tap's 2-channel one.
/// Wrapping both as the tap's format failed on every callback ("the number of buffers (2) does
/// not match the format's number of channel streams (1)", 24,047 times on 26 Nov), and Tito
/// dropped all call audio. The tap's streams come after the speakers' in the device.
public enum TapBuffers {
    /// The index of the tap's buffer: the last one with the tap's channel count. With a single
    /// buffer, that one. Nil when none fits.
    public static func pick(channelsPerBuffer: [UInt32], tapChannels: UInt32) -> Int? {
        if let last = channelsPerBuffer.lastIndex(of: tapChannels) { return last }
        return channelsPerBuffer.count == 1 ? 0 : nil
    }
}

/// The words the speech engine is told to expect in this meeting.
///
/// Names you list come first (people, partners, products: "Priya", "Acme Corp", "Postgres"), then
/// the repo terms, up to `limit`. Apple asks for 100 phrases or fewer; a long list of words that
/// never come up mostly makes the engine write listed words nobody said (research, 26 Nov).
public enum MeetingVocabulary {
    public static let limit = 100

    /// Names typed in Settings, one per line or separated by commas.
    public static func parse(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "\n" || $0 == "," || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    public static func build(names: [String], terms: [String], limit: Int = limit) -> [String] {
        var seen: Set<String> = []
        var out: [String] = []
        for word in names + terms {
            let trimmed = word.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
            out.append(trimmed)
            if out.count == limit { break }
        }
        return out
    }
}

/// How long a meeting's audio is kept. The transcript is kept separately ("Keep meetings").
public enum AudioRetention {
    /// The choices in Settings, in days; 0 means don't save audio, -1 means forever.
    public static let never = 0
    public static let forever = -1
    public static let defaultDays = 30

    /// Which saved meetings' audio to delete now, given when each was recorded.
    public static func expired(_ recorded: [String: Date], days: Int, now: Date) -> [String] {
        guard days != forever else { return [] }
        if days == never { return recorded.keys.sorted() }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        return recorded.filter { $0.value < cutoff }.map(\.key).sorted()
    }
}
