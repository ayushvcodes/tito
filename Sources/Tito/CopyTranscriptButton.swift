import SwiftUI

/// "Copy transcript", which says "Transcript Copied" for two seconds after a click, so you can
/// see the click worked (8 Dec: nothing on screen changed).
struct CopyTranscriptButton: View {
    let copy: () -> Void
    @State private var copied = false
    @State private var reset: Task<Void, Never>?

    var body: some View {
        Button {
            copy()
            copied = true
            reset?.cancel()
            reset = Task {
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { copied = false }
            }
        } label: {
            Label(copied ? "Transcript Copied" : "Copy transcript", systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        .accessibilityLabel(copied ? "Transcript Copied" : "Copy transcript")
    }
}

/// A Copy button that says "Copied!" for two seconds after a click (10 Dec, the Notes tab).
struct CopiedButton: View {
    var title = "Copy"
    let copy: () -> Void
    @State private var copied = false
    @State private var reset: Task<Void, Never>?

    var body: some View {
        Button {
            copy()
            copied = true
            reset?.cancel()
            reset = Task {
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { copied = false }
            }
        } label: {
            Label(copied ? "Copied!" : title, systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        .accessibilityLabel(copied ? "Copied" : title)
    }
}
