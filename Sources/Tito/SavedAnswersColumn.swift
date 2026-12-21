import SwiftUI
import TitoCore

/// A saved meeting's answers, on the right of its transcript like the live page's (5 Dec): those
/// asked during the call and those asked later, newest first, as the same cards. Explain and
/// Check at the bottom ask about the lines selected on the left.
struct SavedAnswersColumn: View {
    /// The answers, saved and being written (SavedAskController.withPending).
    let answers: [AnswerRecord]
    /// Answers still being written, with what the agent is doing.
    let pending: [UUID: String]
    let entries: [RepoIndexEntry]
    /// How many lines are selected on the left.
    let selected: Int
    /// Why nothing can be asked here (answers off, the meeting being recorded), or nil.
    let unavailable: String?
    /// The answer to open and scroll to (a click on its marker in the transcript), with a count
    /// so the same answer can be asked for twice.
    let focus: (id: UUID, count: Int)?
    let onAsk: (AskRequest.Kind) -> Void
    let onLocate: (UUID) -> Void
    /// Answers opened or folded by hand; with none, the newest is open.
    @State private var open: Set<UUID> = []
    @State private var folded: Set<UUID> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if answers.isEmpty {
                Text("No questions yet. Select lines on the left, then press Explain or Check.")
                    .font(Theme.body).foregroundStyle(.secondary)
                    .padding(Theme.s4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer()
            } else {
                ScrollViewReader { scroller in
                    ScrollView { cards }
                        .onChange(of: focus?.count) { _, _ in
                            guard let id = focus?.id else { return }
                            folded.remove(id)
                            open.insert(id)
                            withAnimation(Theme.fold(reduceMotion)) { scroller.scrollTo(id, anchor: .top) }
                        }
                }
            }
            Divider()
            bar
        }
    }

    private var newestFirst: [AnswerRecord] {
        answers.sorted { $0.createdAt > $1.createdAt }
    }

    private var cards: some View {
        let list = newestFirst
        return VStack(spacing: Theme.s1) {
            ForEach(list) { answer in
                let card = AnswerCard(answer, activity: pending[answer.id])
                let isOpen = !folded.contains(answer.id) && (open.contains(answer.id) || answer.id == list.first?.id || pending[answer.id] != nil)
                Group {
                    if isOpen {
                        CardView(card: card, entries: entries,
                                 onFold: { withAnimation(Theme.fold(reduceMotion)) { open.remove(answer.id); folded.insert(answer.id) } },
                                 onCopy: { AnswerCard.copy(card, entries: entries) },
                                 onLocate: { onLocate(answer.id) },
                                 note: answer.askedLater == true ? "asked later, " + Self.laterText(answer.createdAt) : "at " + TimeText.clock(answer.askedAt))
                    } else {
                        FoldedCard(card: card) {
                            withAnimation(Theme.fold(reduceMotion)) { folded.remove(answer.id); open.insert(answer.id) }
                            onLocate(answer.id)
                        }
                    }
                }
                .id(answer.id)
            }
        }
        .padding(Theme.s2)
    }

    private var bar: some View {
        VStack(alignment: .leading, spacing: Theme.s2) {
            Text(selectionText).font(Theme.small).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Button("Explain") { onAsk(.explain) }
                    .help("What the selected lines refer to in our code, and how it's built")
                Button("Check") { onAsk(.check) }
                    .help("Does what was said in the selected lines match the code on dev?")
                Spacer()
            }
            .buttonStyle(.bordered).tint(Theme.signal)
            .disabled(unavailable != nil || selected == 0)
        }
        .padding(.horizontal, Theme.s3)
        .padding(.vertical, Theme.s2)
    }

    private var selectionText: String {
        if let unavailable { return unavailable }
        switch selected {
        case 0: return "Select lines on the left to ask about them. Answers read the code as it is now."
        case 1: return "1 line selected"
        case let n: return "\(n) lines selected"
        }
    }

    /// "Sat 5 Dec, 3:10 PM", with the year when it isn't this year.
    static func laterText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        let thisYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        f.dateFormat = thisYear ? "EEE d MMM, h:mm a" : "EEE d MMM yyyy, h:mm a"
        return f.string(from: date)
    }
}

extension AnswerCard {
    /// A saved answer as a card. `activity`: still being written, and what the agent is doing.
    init(_ a: AnswerRecord, activity: String?) {
        let status: Status
        if let activity {
            status = .streaming(markdown: a.markdown ?? "", activity: activity)
        } else if let markdown = a.markdown {
            status = .done(markdown: markdown, seconds: a.seconds)
        } else {
            status = .failed(a.error ?? "No answer came back.")
        }
        self.init(id: a.id.uuidString, kind: a.kind, subject: a.subject, question: a.question, started: a.createdAt,
                  askedAt: a.askedAt, status: status, expanded: true, cost: a.cost, costEstimated: a.costEstimated ?? false)
    }

    /// Rich text for Slack and mail, plain text with real bullets for everything else.
    static func copy(_ card: AnswerCard, entries: [RepoIndexEntry]) {
        guard case .done(let markdown, _) = card.status else { return }
        Clipboard.write(html: AnswerClipboard.html(SourceLinks.linkify(markdown, entries: entries), entries: entries),
                        plain: AnswerClipboard.plain(markdown))
    }
}
