import SwiftUI
import TitoCore

/// "Nobody spoke for the last 10:55. Trim the meeting to the conversation?" Shown on a saved
/// meeting with 2 minutes or more of silence before the first words or after the last
/// (MeetingTrim.suggestion), typically listening left on after a call (5 Dec). Not now hides it
/// for that meeting for good.
struct TrimOffer: View {
    let record: MeetingRecord
    let suggestion: (from: Double, to: Double)
    let trimming: Bool
    let onTrim: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.s2) {
            Image(systemName: "scissors").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(Self.text(duration: record.duration, suggestion: suggestion))
                .font(Theme.small).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Not now", action: onDismiss)
            Button(trimming ? "Trimming…" : "Trim", action: onTrim).disabled(trimming)
        }
    }

    static func text(duration: Double, suggestion s: (from: Double, to: Double)) -> String {
        let before = s.from, after = duration - s.to
        var quiet: [String] = []
        if before > 0 { quiet.append("the first \(TimeText.clock(before))") }
        if after > 0 { quiet.append("the last \(TimeText.clock(after))") }
        return "Nobody spoke for \(quiet.joined(separator: " and ")). Trim the meeting to the conversation, \(TimeText.clock(s.from))–\(TimeText.clock(s.to))?"
    }

    private static let key = "trimOfferDismissed"
    static func dismissed(_ id: UUID) -> Bool {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).contains(id.uuidString)
    }
    static func dismiss(_ id: UUID) {
        UserDefaults.standard.set((UserDefaults.standard.stringArray(forKey: key) ?? []) + [id.uuidString], forKey: key)
    }
}

/// After a trim: the original is kept for 7 days, with Undo trim.
struct TrimKept: View {
    let until: Date
    let onUndo: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.s2) {
            Image(systemName: "scissors").foregroundStyle(.secondary).accessibilityHidden(true)
            Text("Trimmed. The full meeting is kept until \(until.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))), in case you want it back.")
                .font(Theme.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Undo trim", action: onUndo)
        }
    }
}

/// After deleting transcript lines (10 Dec), on the saved page and the live one: Undo, also ⌘Z,
/// until you close it, leave the meeting, or delete again. Says plainly that the audio is unchanged.
struct DeletedLinesBanner: View {
    let count: Int
    let onUndo: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.s2) {
            Image(systemName: "trash").foregroundStyle(.secondary).accessibilityHidden(true)
            Text("\(count == 1 ? "1 line" : "\(count) lines") deleted from the transcript. The audio still has \(count == 1 ? "it" : "them").")
                .font(Theme.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Undo", action: onUndo).keyboardShortcut("z", modifiers: .command)
            Button(action: onClose) { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Close")
                .accessibilityLabel("Close")
        }
    }
}
