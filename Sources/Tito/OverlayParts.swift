import TitoCore
import SwiftUI

// The overlay's parts. It's a stage, not a document: dark glass, the newest verdict at display
// size, quiet history, live captions at the foot, one input. Controls appear on hover.

/// Overlay type: larger and more contrasted than the main window, because it's read at a glance.
enum Stage {
    static let verdict = Font.system(size: 24 * Theme.scale, weight: .bold)
    static let headline = Font.system(size: 15 * Theme.scale, weight: .medium)
    static let evidence = Font.system(size: 13.5 * Theme.scale)
    static let caption = Font.system(size: 15 * Theme.scale, weight: .medium)
    static let quiet = Font.system(size: 13 * Theme.scale)
    /// Small caps for metadata: tracked, so it whispers.
    static let meta = Font.system(size: 10.5 * Theme.scale, weight: .semibold)
    static let clock = Font.system(size: 13 * Theme.scale, weight: .semibold, design: .rounded).monospacedDigit()
    /// Links on dark glass: a light neutral grey, brighter than the text around it so it still
    /// reads as a link, with no colour to pull the eye mid-call (5 Dec; it was a soft blue).
    static let link = Color(white: 0.92)
}

/// Metadata in small caps: CHECK · 13.8 S.
struct MetaText: View {
    let text: String

    var body: some View {
        Text(text.uppercased()).font(Stage.meta).tracking(0.9).foregroundStyle(.primary.opacity(0.42))
    }
}

/// The newest answer, set straight on the glass: verdict, headline, evidence, what it was about.
struct HeroAnswer: View {
    let card: AnswerCard
    let entries: [RepoIndexEntry]
    let showActions: Bool
    let onCopy: () -> Void
    let onFold: () -> Void
    let onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                MetaText(text: card.kind.label)
                elapsed
                Spacer(minLength: 0)
                actions.opacity(showActions ? 1 : 0)
            }
            content
            Text("“\(card.question ?? card.subject)”")
                .font(Stage.quiet).italic()
                .foregroundStyle(.primary.opacity(0.38))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var content: some View {
        switch card.status {
        case .failed(let message):
            WarningRow(text: message)
        default:
            if let s = card.summary {
                if let v = s.verdict {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: v.symbol).font(.system(size: 21 * Theme.scale, weight: .semibold)).foregroundStyle(v.color)
                            .symbolEffect(.bounce, options: .nonRepeating, value: v)
                        Text(v.label).font(Stage.verdict).tracking(-0.3)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Verdict: \(v.label)")
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.96).combined(with: .opacity))
                }
                if let h = s.headline {
                    Text(h).font(s.verdict == nil ? Font.system(size: 19 * Theme.scale, weight: .semibold) : Stage.headline)
                        .foregroundStyle(.primary.opacity(s.verdict == nil ? 1 : 0.86))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Evidence(blocks: s.blocks, entries: entries)
            }
            if case .streaming(_, let doing) = card.status { Working(text: doing ?? "Thinking") }
            if case .thinking = card.status { Working(text: "Starting") }
        }
    }

    @ViewBuilder private var elapsed: some View {
        if card.isWaiting {
            TimelineView(.periodic(from: card.started, by: 1)) { context in
                MetaText(text: "· \(Int(context.date.timeIntervalSince(card.started))) s")
            }
        } else if let s = card.settledMeta {
            MetaText(text: "· " + s)
        }
    }

    private var actions: some View {
        HStack(spacing: 2) {
            if case .done = card.status { GlassIcon(label: "Copy", symbol: "doc.on.doc", action: onCopy).help("Copy the answer (rich text for Slack)") }
            GlassIcon(label: "Fold", symbol: "chevron.up", action: onFold).help("Fold to one line")
            GlassIcon(label: "Dismiss", symbol: "xmark", action: onClose).help("Remove this answer")
        }
    }
}

/// The evidence under a verdict: quiet points with a small dot, sources as links.
struct Evidence: View {
    let blocks: [MarkdownBlocks.Block]
    let entries: [RepoIndexEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let t): line(t)
                case .bullet(let t):
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Circle().fill(.primary.opacity(0.32)).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
                            .accessibilityHidden(true)
                        line(t)
                    }
                }
            }
        }
        .textSelection(.enabled)
    }

    private func line(_ text: String) -> some View {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let parsed = (try? AttributedString(markdown: SourceLinks.linkify(text, entries: entries), options: options)) ?? AttributedString(text)
        let rendered = SafeLinks.filter(parsed, entries: entries)
        return Text(rendered).font(Stage.evidence).foregroundStyle(.primary.opacity(0.74)).lineSpacing(2)
            .tint(Stage.link)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// What the agent is doing, honestly, while the answer is written.
struct Working: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text + "…").font(Stage.quiet).foregroundStyle(.primary.opacity(0.55))
        }
        .accessibilityElement(children: .combine)
    }
}

/// An older answer: its verdict or headline in one quiet line. Brightens on hover.
struct HistoryRow: View {
    let card: AnswerCard
    let onOpen: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                symbol.frame(width: 16)
                Text(line).font(Stage.quiet).lineLimit(1).foregroundStyle(.primary.opacity(hover ? 0.92 : 0.6))
                Spacer(minLength: 8)
                MetaText(text: [card.kind.label, card.settledMeta].compactMap { $0 }.joined(separator: " · "))
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Open this answer")
        .accessibilityLabel("\(card.kind.label): \(line)")
    }

    private var line: String {
        if case .failed(let m) = card.status { return m }
        return card.summary?.oneLine ?? card.question ?? card.subject
    }

    @ViewBuilder private var symbol: some View {
        if let v = card.summary?.verdict {
            Image(systemName: v.symbol).foregroundStyle(v.color)
        } else if card.isWaiting {
            ProgressView().controlSize(.mini)
        } else {
            Image(systemName: card.kindSymbol).foregroundStyle(.primary.opacity(0.45))
        }
    }
}

/// Live captions: the line being said, bright, and the one before it, fading.
struct CaptionStrip: View {
    let lines: [TranscriptLine]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let recent = Array(lines.suffix(2))
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(recent.enumerated()), id: \.element.id) { i, line in
                let current = i == recent.count - 1
                let speaker = Text(line.speaker.label.uppercased() + "  ").font(Stage.meta).tracking(0.9).foregroundColor(.primary.opacity(0.35))
                let words = Text(line.text).font(current ? Stage.caption : Stage.quiet)
                Text("\(speaker)\(words)")
                    .foregroundStyle(.primary.opacity(current ? (line.isFinal ? 0.92 : 0.7) : 0.34))
                    .lineLimit(current ? 2 : 1)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.9), value: recent.map(\.id))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Latest: " + (recent.last.map { "\($0.speaker.label): \($0.text)" } ?? ""))
    }
}

/// One input: type a question, or press a keycap. Teaches the keys while offering the buttons.
struct AskPill: View {
    @ObservedObject var ask: AskController
    let window: Double
    let unavailable: String?
    let explainKey: String
    let checkKey: String
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkle").foregroundStyle(.primary.opacity(0.45)).accessibilityHidden(true)
            TextField(placeholder, text: $ask.question)
                .textFieldStyle(.plain)
                .font(Stage.quiet)
                .focused($typing)
                .onSubmit { ask.ask(.ask, window: window) }
            KeycapButton(key: explainKey, label: "Explain") { ask.ask(.explain, window: window) }
                .help("What this refers to in our code, and how it's built")
            KeycapButton(key: checkKey, label: "Check") { ask.ask(.check, window: window) }
                .help("Does what was said match the code on dev?")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(Capsule().fill(.primary.opacity(typing ? 0.12 : 0.08)))
        .overlay(Capsule().stroke(.primary.opacity(typing ? 0.25 : 0.0)))
        .disabled(unavailable != nil)
        .onChange(of: ask.focusRequest) { typing = true }
    }

    private var placeholder: String {
        ask.selection.isEmpty ? "Ask anything…" : "Ask about the selection…"
    }
}

/// A keycap and its action: "E  Explain".
struct KeycapButton: View {
    let key: String
    let label: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(key)
                    .font(.system(size: 11 * Theme.scale, weight: .semibold, design: .rounded))
                    .frame(minWidth: 18, minHeight: 18)
                    .background(RoundedRectangle(cornerRadius: 5).stroke(.primary.opacity(0.3)))
                Text(label).font(.system(size: 12.5 * Theme.scale, weight: .medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(.primary.opacity(hover ? 0.14 : 0.0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(label)
        .accessibilityHint("Shortcut \(key)")
    }
}

/// A small icon on the glass that brightens on hover.
struct GlassIcon: View {
    let label: String
    let symbol: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Label(label, systemImage: symbol).labelStyle(.iconOnly)
                .font(.system(size: 12 * Theme.scale, weight: .medium))
                .frame(width: 24, height: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(hover ? 0.14 : 0)))
                .foregroundStyle(.primary.opacity(hover ? 0.95 : 0.55))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// The tvOS primary button: a pill in the text colour with the glass's colour for its label,
/// so white on dark glass and black on light.
struct StagePrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13 * Theme.scale, weight: .semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.primary.opacity(configuration.isPressed ? 0.8 : 1)))
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

/// The recording light: a pulsing red dot and the clock, no box.
struct LiveClock: View {
    let text: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "circle.fill").font(.system(size: 8 * Theme.scale)).foregroundStyle(.red)
                .symbolEffect(.pulse, options: .repeating)
                .accessibilityHidden(true)
            Text(text).font(Stage.clock).foregroundStyle(.primary.opacity(0.9))
        }
    }
}
