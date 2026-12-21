import AppKit
import SwiftUI
import TitoCore

/// The box for fixing a transcript by hand. In a saved meeting it holds the clicked word (or
/// the selected phrase); in the live transcript, the whole line. Return fixes, Esc cancels.
struct FixTextView: View {
    let title: String
    let original: String
    /// How many whole-word matches of the original the meeting has; "Fix all" shows above 1.
    /// Nil for a whole line, where the changed words are worked out on Fix.
    let matches: Int?
    let onFix: (_ text: String, _ everywhere: Bool, _ future: Bool) -> Void
    let onCancel: () -> Void
    @State private var text: String
    @State private var everywhere = false
    @State private var future = false
    @FocusState private var focused: Bool

    init(title: String, original: String, matches: Int?, onFix: @escaping (String, Bool, Bool) -> Void, onCancel: @escaping () -> Void) {
        self.title = title
        self.original = original
        self.matches = matches
        self.onFix = onFix
        self.onCancel = onCancel
        _text = State(initialValue: original)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.s3) {
            Text(title).font(Theme.bodyStrong)
            TextField("Fixed text", text: $text, axis: matches == nil ? .vertical : .horizontal)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .focused($focused)
                .onSubmit(commit)
            if let matches, matches > 1 {
                Toggle("Fix all \(matches) in this meeting", isOn: $everywhere)
            } else if matches == nil {
                Toggle("Fix the same words everywhere in this meeting", isOn: $everywhere)
            }
            Toggle("Also fix in future meetings", isOn: $future)
            Text("Future fixes are listed in Settings › Meetings, where you can remove them.")
                .font(Theme.small).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Fix", action: commit).keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || text == original)
            }
        }
        .padding(Theme.s4)
        .frame(width: 320 * Theme.scale)
        .onAppear { focused = true }
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != original else { return }
        onFix(trimmed, everywhere, future)
    }
}

/// Shows FixTextView in a popover next to a spot in an AppKit view.
@MainActor
final class FixPopover: NSObject, NSPopoverDelegate {
    private var popover: NSPopover?

    func show(_ content: FixTextView, at rect: NSRect, in view: NSView) {
        popover?.close()
        let p = NSPopover()
        p.behavior = .transient
        p.delegate = self
        p.contentViewController = NSHostingController(rootView: content)
        p.show(relativeTo: rect, of: view, preferredEdge: .maxY)
        popover = p
    }

    func close() {
        popover?.close()
        popover = nil
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
    }
}
