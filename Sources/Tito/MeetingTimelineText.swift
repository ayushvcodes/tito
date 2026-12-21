import AppKit
import SwiftUI
import TitoCore

/// A saved meeting's timeline as one native text view: what was said, with each answer set in
/// after the turn it was asked during. One text, so a drag selects across any number of turns,
/// ⌘A selects all of it, and ⌘C copies only what was said: speaker labels, times and answers
/// are shown but left out of a copy (30 Nov). Before, each turn was its own selectable
/// text and a selection stopped at the end of the turn.
///
/// Fixing: a click on a word (no drag) opens a box to fix it; with words selected, right-click
/// › Fix… fixes the phrase (1 Dec). Nil `onFix` (the meeting being recorded) turns it off.
struct MeetingTimelineText: NSViewRepresentable {
    let record: MeetingRecord
    let entries: [RepoIndexEntry]
    /// Lines left out of view (repeats of the call); empty shows every line.
    var hidden: Set<Int> = []
    var onFix: ((_ line: Int, _ range: NSRange, _ to: String, _ everywhere: Bool, _ future: Bool) -> Void)? = nil
    /// Right-click a line › End meeting here. Nil for the meeting being recorded.
    var onEndHere: ((_ line: Int) -> Void)? = nil
    /// Plays the audio of these lines (selection, or right-click › Play). Nil without saved audio.
    var onPlay: ((_ lines: Set<Int>) -> Void)? = nil
    /// Space with nothing selected, Esc, and a click on a turn's time.
    var onToggle: (() -> Void)? = nil
    var onStop: (() -> Void)? = nil
    var onPlayFrom: ((_ seconds: Double) -> Void)? = nil
    /// The line being played, highlighted and kept in view.
    var playingLine: Int? = nil
    /// Answers asked after the meeting that are still being written, with what the agent is doing.
    var pending: [UUID: String] = [:]
    /// Right-click › Explain or Check. Nil for the meeting being recorded (the live page asks).
    var onAsk: ((AskRequest.Kind, Set<Int>) -> Void)? = nil
    /// The transcript lines selected, as the selection changes.
    var onSelect: ((Set<Int>) -> Void)? = nil
    /// A click on an answer's marker: open its card on the right.
    var onOpenAnswer: ((UUID) -> Void)? = nil
    /// Show in transcript: the answer whose turn to mark and scroll to, with a count so the same
    /// answer can be asked for twice.
    var locate: (id: UUID, count: Int)? = nil
    /// Right-click › Delete, or the Delete key: delete these lines. Nil for the meeting being recorded.
    var onDelete: ((Set<Int>) -> Void)? = nil

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let text = TimelineTextView()
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.isRichText = true
        text.textContainerInset = NSSize(width: Theme.s5, height: Theme.s5)
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = false
        text.linkTextAttributes = [.foregroundColor: NSColor.linkColor, .cursor: NSCursor.pointingHand]
        scroll.documentView = text
        text.textStorage?.setAttributedString(MeetingTimelineText.build(record, entries: entries, hidden: hidden, pending: pending))
        configure(text)
        // Focused at once, so ⌘A works without clicking into the text first.
        DispatchQueue.main.async { text.window?.makeFirstResponder(text) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? TimelineTextView else { return }
        let built = MeetingTimelineText.build(record, entries: entries, hidden: hidden, pending: pending)
        if text.textStorage?.isEqual(to: built) != true { text.textStorage?.setAttributedString(built) }
        configure(text)
    }

    private func configure(_ text: TimelineTextView) {
        let record = record
        text.onFix = onFix
        text.onEndHere = onEndHere
        text.onPlay = onPlay
        text.onToggle = onToggle
        text.onStop = onStop
        text.onPlayFrom = onPlayFrom
        text.onAsk = onAsk
        text.onSelect = onSelect
        text.onOpenAnswer = onOpenAnswer
        text.onDelete = onDelete
        let groups = record.turnGroups(hidden: hidden)
        text.turnOf = { line in groups.first { $0.contains(line) } ?? [line] }
        if let locate { text.locate(answer: locate.id, count: locate.count) }
        text.highlight(line: playingLine)
        text.lineCount = record.lines.count
        text.lineEnd = { i in record.lines.indices.contains(i) ? record.lines[i].end : 0 }
        text.count = { record.count($0) }
        // No hover tooltip: one on the whole text showed over other apps' windows (5 Dec). The hint
        // is a line above the transcript instead (MeetingDetailView.fixHint).
        text.toolTip = nil
    }

    // MARK: - The text

    static func build(_ r: MeetingRecord, entries: [RepoIndexEntry], hidden: Set<Int> = [],
                      pending: [UUID: String] = [:]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        // The line indices in each turn: consecutive visible lines by one speaker. Hidden lines
        // (the call heard again by the mic, see Repeats) are left out; indices stay the stored ones.
        let groups = r.turnGroups(hidden: hidden)
        let turns = groups.map { (speaker: r.lines[$0[0]].speaker, start: r.lines[$0[0]].start) }
        if turns.isEmpty {
            out.append(NSAttributedString(string: "Nothing was said in this meeting.", attributes: style(.body, color: .secondaryLabelColor)))
            return out
        }
        // An answer belongs to the last turn that started before it was asked.
        let starts = turns.map(\.start)
        let grouped = Dictionary(grouping: r.answers) { a in max(0, (starts.lastIndex { $0 <= a.askedAt }) ?? 0) }
        for (index, turn) in turns.enumerated() {
            var label = style(.label, color: NSColor.labelColor.withAlphaComponent(turn.speaker == .me ? 0.6 : 0.4), before: index == 0 ? 0 : Theme.s4)
            label[.kern] = 0.9
            label[.notSpoken] = true
            var time = style(.small, color: .secondaryLabelColor, before: index == 0 ? 0 : Theme.s4)
            time[.notSpoken] = true
            label[.playFrom] = turn.start
            time[.playFrom] = turn.start
            let turnStart = out.length
            out.append(NSAttributedString(string: turn.speaker.label.uppercased(), attributes: label))
            out.append(NSAttributedString(string: "  " + TimeText.clock(turn.start) + "\n", attributes: time))
            // Each transcript line tagged with its index, so a click maps back to the line it fixes.
            for (n, lineIndex) in groups[index].enumerated() {
                var body = style(.body)
                body[.lineIndex] = lineIndex
                if n > 0 { out.append(NSAttributedString(string: " ", attributes: style(.body))) }
                out.append(NSAttributedString(string: r.lines[lineIndex].text, attributes: body))
            }
            out.append(NSAttributedString(string: "\n", attributes: style(.body)))
            for answer in grouped[index] ?? [] {
                out.append(marker(answer, turnStart: turnStart, pending: pending[answer.id]))
            }
        }
        out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1))  // the last newline
        return out
    }

    /// Where an answer was asked: one line, "↳ Explain: the headline", that opens its card on the
    /// right. Tagged with the turn it follows, so Show in transcript can mark that turn.
    private static func marker(_ a: AnswerRecord, turnStart: Int, pending: String?) -> NSAttributedString {
        let line: String
        if pending != nil {
            line = "being written…"
        } else if let markdown = a.markdown {
            line = AnswerSummary.make(markdown: markdown, kind: a.kind).oneLine ?? a.subject
        } else {
            line = a.error ?? "no answer"
        }
        let short = line.count > 90 ? String(line.prefix(89)) + "…" : line
        var attributes = style(.small, color: .linkColor, indent: Theme.s5, before: Theme.s1)
        attributes[.link] = URL(string: "tito-answer:\(a.id.uuidString)")
        attributes[.notSpoken] = true
        attributes[.answerID] = a.id.uuidString
        attributes[.answerTurnStart] = turnStart
        return NSAttributedString(string: "↳ \(a.kind.label)\(a.askedLater == true ? " (later)" : ""): \(short)\n", attributes: attributes)
    }

    private enum Face { case body, bodyStrong, small, label }

    private static func style(_ face: Face, color: NSColor = .labelColor, indent: CGFloat = 0, before: CGFloat = 0,
                              hanging: CGFloat = 0) -> [NSAttributedString.Key: Any] {
        let font: NSFont = switch face {
        case .body: .systemFont(ofSize: 14 * Theme.scale)
        case .bodyStrong: .systemFont(ofSize: 14 * Theme.scale, weight: .semibold)
        case .small: .systemFont(ofSize: 12 * Theme.scale)
        case .label: .systemFont(ofSize: 10.5 * Theme.scale, weight: .semibold)
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.firstLineHeadIndent = indent
        paragraph.headIndent = indent + hanging
        paragraph.paragraphSpacingBefore = before
        paragraph.lineSpacing = 2
        if hanging > 0 { paragraph.tabStops = [NSTextTab(textAlignment: .left, location: indent + hanging)] }
        return [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
    }
}

extension NSAttributedString.Key {
    /// Shown in a saved meeting's text but not part of what was said: speaker labels, times,
    /// answers. ⌘C leaves it out.
    static let notSpoken = NSAttributedString.Key("TitoNotSpoken")
    /// The index in `MeetingRecord.lines` of the transcript line this text came from.
    static let lineIndex = NSAttributedString.Key("TitoLineIndex")
    /// On a turn's speaker label and time: a click plays from this many seconds.
    static let playFrom = NSAttributedString.Key("TitoPlayFrom")
    /// On an answer's marker: the answer's ID, and where the turn it follows starts.
    static let answerID = NSAttributedString.Key("TitoAnswerID")
    static let answerTurnStart = NSAttributedString.Key("TitoAnswerTurnStart")
}
