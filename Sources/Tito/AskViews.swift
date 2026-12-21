import TitoCore
import SwiftUI

/// Under the transcript: what's selected, and the three ways to ask about it. When nothing
/// can be asked (answers off, nothing said yet) the buttons are off and the reason shows.
struct AskBar: View {
    @ObservedObject var ask: AskController
    let window: Double
    let expanded: Bool
    /// Why asking can't work right now, or nil.
    let unavailable: String?
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.s2) {
            if expanded {
                HStack(spacing: Theme.s2) {
                    Text(selectionText).font(Theme.small).foregroundStyle(.secondary)
                    Spacer()
                    if ask.selection.isEmpty {
                        Button("Select last 2 min") { ask.selectLast(AskBuilder.defaultWindow) }
                    } else {
                        Button("Clear") { ask.clearSelection() }
                    }
                }
                .controlSize(.small)
            }
            HStack(spacing: 6) {
                Button("Explain") { ask.ask(.explain, window: window) }
                    .help("What this refers to in our code, and how it's built")
                    .buttonStyle(.bordered).tint(Theme.signal)
                Button("Check") { ask.ask(.check, window: window) }
                    .help("Does what was said match the code on dev?")
                    .buttonStyle(.bordered).tint(Theme.signal)
                TextField(placeholder, text: $ask.question)
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.body)
                    .focused($typing)
                    .onSubmit { ask.ask(.ask, window: window) }
            }
            .disabled(unavailable != nil)
            if unavailable == nil, let problem = ask.problem {
                WarningRow(text: problem)
            }
        }
        .padding(.horizontal, Theme.s3)
        .padding(.vertical, Theme.s2)
        .onChange(of: ask.focusRequest) { typing = true }
    }

    private var placeholder: String {
        if let unavailable { return unavailable }
        return ask.selection.isEmpty ? "Ask about the last \(TimeText.span(window))…" : "Ask about the selection…"
    }

    private var selectionText: String {
        switch ask.selection.count {
        case 0: "Nothing selected: questions use the last \(TimeText.span(window))."
        case 1: "1 line selected"
        case let n: "\(n) lines selected"
        }
    }
}

/// Answers, newest first. The newest is open; older ones fold to their verdict or headline.
struct AnswerCardsView: View {
    @ObservedObject var ask: AskController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Theme.s1) {
            ForEach(ask.cards) { card in
                Group {
                    if card.expanded {
                        CardView(card: card, entries: ask.entries,
                                 onFold: { withAnimation(Theme.fold(reduceMotion)) { ask.toggle(card) } },
                                 onCopy: { ask.copy(card) },
                                 onClose: { withAnimation(Theme.fold(reduceMotion)) { ask.dismiss(card) } })
                    } else {
                        FoldedCard(card: card) { withAnimation(Theme.fold(reduceMotion)) { ask.toggle(card) } }
                    }
                }
                .transition(reduceMotion ? .opacity : Theme.arrive)
            }
        }
        .animation(Theme.fold(reduceMotion), value: ask.cards.map(\.id))
        .padding(Theme.s2)
    }
}

extension AnswerCard {
    /// For an answer without a verdict: what kind of question it was.
    var kindSymbol: String {
        switch kind {
        case .explain: "text.magnifyingglass"
        case .check: "checklist"
        case .ask: "questionmark.bubble"
        case .notes: "list.bullet.rectangle"
        }
    }

    var secondsText: String? {
        if case .done(_, let s?) = status { return String(format: "%.1f s", s) }
        return nil
    }

    /// "worth $0.0412": what the answer used, at Claude's prices. A failed answer has a worth
    /// too: Tito stopped it, and the tokens were still used.
    var worthText: String? {
        switch status {
        case .done, .failed: UsageText.worth(cost, estimated: costEstimated)
        default: nil
        }
    }

    /// The time and the worth, for the line under a finished or failed answer.
    var settledMeta: String? {
        let parts = [secondsText, worthText].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// An answer folded to one line; a click opens it. Also on a saved meeting's page.
struct FoldedCard: View {
    let card: AnswerCard
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: Theme.s2) {
                symbol
                Text(line).font(Theme.body).lineLimit(1)
                Spacer(minLength: Theme.s2)
                if card.isWaiting { ProgressView().controlSize(.mini) }
                Text([card.kind.label, card.settledMeta].compactMap { $0 }.joined(separator: " · "))
                    .font(Theme.small).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.horizontal, Theme.s2)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverHighlight()
        .help("Open this answer")
        .accessibilityLabel("\(card.kind.label): \(line)")
        .accessibilityHint("Opens the answer")
    }

    private var line: String {
        if case .failed(let message) = card.status { return message }
        return card.summary?.oneLine ?? card.question ?? card.subject
    }

    @ViewBuilder private var symbol: some View {
        if let v = card.summary?.verdict {
            Image(systemName: v.symbol).foregroundStyle(v.color)
        } else if case .failed = card.status {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
        } else {
            Image(systemName: card.kindSymbol).foregroundStyle(.secondary)
        }
    }
}

/// An open answer. Also on a saved meeting's page, where it has no Dismiss (`onClose` nil),
/// a Show in transcript button (`onLocate`) and, for one asked later, a note saying when.
struct CardView: View {
    let card: AnswerCard
    let entries: [RepoIndexEntry]
    let onFold: () -> Void
    let onCopy: () -> Void
    var onClose: (() -> Void)? = nil
    var onLocate: (() -> Void)? = nil
    var note: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.s2) {
            content
            footer
        }
        .padding(Theme.s3)
        .background(RoundedRectangle(cornerRadius: Theme.cardRadius).fill(.background.opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).stroke(Theme.cardStroke))
        .hoverLift(1.006)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var content: some View {
        switch card.status {
        case .thinking:
            activity("Starting")
        case .streaming(let markdown, let doing):
            if let summary = card.summary { SummaryView(summary: summary, entries: entries) }
            if markdown.isEmpty || doing != nil { activity(doing ?? "Thinking") }
        case .done:
            if let summary = card.summary { SummaryView(summary: summary, entries: entries) }
        case .failed(let message):
            WarningRow(text: message)
        }
    }

    private func activity(_ text: String) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(text + "…").font(Theme.body).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        HStack(spacing: Theme.s2) {
            Text(card.kind.label).font(Theme.smallStrong).foregroundStyle(.secondary)
            if let note { Text(note).font(Theme.small).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
            Text(card.question.map { "“\($0)”" } ?? "“\(card.subject)”")
                .font(Theme.small).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                .help(card.question ?? card.subject)
            Spacer(minLength: Theme.s1)
            elapsed
            if case .done = card.status {
                iconButton("Copy", "doc.on.doc", action: onCopy).help("Copy the answer (rich text for Slack)")
            }
            if let onLocate {
                iconButton("Show in transcript", "text.line.first.and.arrowtriangle.forward", action: onLocate)
                    .help("Show where in the meeting this was asked")
            }
            iconButton("Fold", "chevron.up", action: onFold).help("Fold to one line")
            if let onClose { iconButton("Dismiss", "xmark", action: onClose).help("Remove this answer") }
        }
    }

    @ViewBuilder private var elapsed: some View {
        if card.isWaiting {
            TimelineView(.periodic(from: card.started, by: 1)) { context in
                Text("\(Int(context.date.timeIntervalSince(card.started))) s")
                    .font(Theme.small).monospacedDigit().foregroundStyle(.secondary)
            }
        } else if let s = card.settledMeta {
            Text(s).font(Theme.small).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func iconButton(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: symbol).labelStyle(.iconOnly).frame(width: 16, height: 16)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .hoverHighlight()
    }
}

/// An answer, verdict first: the verdict as a symbol and words, the headline, then the points.
struct SummaryView: View {
    let summary: AnswerSummary
    let entries: [RepoIndexEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let v = summary.verdict {
                VerdictBadge(verdict: v)
                if let h = summary.headline { Text(h).font(Theme.bodyStrong).fixedSize(horizontal: false, vertical: true) }
            } else if let h = summary.headline {
                Text(h).font(Theme.headline).fixedSize(horizontal: false, vertical: true)
            }
            BlocksView(blocks: summary.blocks, entries: entries)
        }
        .textSelection(.enabled)
    }
}

/// Markdown laid out as blocks: bullets with a hanging indent, paragraphs, inline styling,
/// and repo paths as links to the file at the indexed commit.
struct BlocksView: View {
    let blocks: [MarkdownBlocks.Block]
    let entries: [RepoIndexEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.s1) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let text):
                    inline(text)
                case .bullet(let text):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
                        inline(text)
                    }
                }
            }
        }
        .font(Theme.body)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inline(_ text: String) -> some View {
        let linked = SourceLinks.linkify(text, entries: entries)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let parsed = (try? AttributedString(markdown: linked, options: options)) ?? AttributedString(text)
        return Text(SafeLinks.filter(parsed, entries: entries)).fixedSize(horizontal: false, vertical: true)
    }
}

/// Markdown (bullets, bold, code, links) as blocks. Used for answers outside a card and for
/// the repo notes.
struct MarkdownText: View {
    let markdown: String
    var entries: [RepoIndexEntry] = []

    init(_ markdown: String, entries: [RepoIndexEntry] = []) {
        self.markdown = markdown
        self.entries = entries
    }

    var body: some View {
        BlocksView(blocks: MarkdownBlocks.parse(markdown), entries: entries).textSelection(.enabled)
    }
}
