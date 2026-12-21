import AppKit
import TitoCore

/// Keeps lines readable on a wide window: at most 700 points of text, set from the left.
/// ⌘C copies only the spoken words in the selection, a paragraph per turn.
final class TimelineTextView: NSTextView {
    var onFix: ((Int, NSRange, String, Bool, Bool) -> Void)?
    var onEndHere: ((Int) -> Void)?
    var onPlay: ((Set<Int>) -> Void)?
    var onToggle: (() -> Void)?
    var onStop: (() -> Void)?
    var onPlayFrom: ((Double) -> Void)?
    /// Right-click › Explain or Check: the lines to ask about. Nil turns those items off.
    var onAsk: ((AskRequest.Kind, Set<Int>) -> Void)?
    /// The transcript lines the selection covers, whenever it changes (for ⌥⌘E and ⌥⌘K).
    var onSelect: ((Set<Int>) -> Void)?
    var onOpenAnswer: ((UUID) -> Void)?
    /// Right-click › Delete, or the Delete key with lines selected: the lines to delete. Nil turns it off.
    var onDelete: ((Set<Int>) -> Void)?
    /// The lines of the turn (paragraph) a line is in, as shown.
    var turnOf: (Int) -> [Int] = { [$0] }
    private var deleteLines: Set<Int> = []
    private var deleteTurn: Set<Int> = []
    private var located: (count: Int, range: NSRange)?
    private var askLines: Set<Int> = []
    private var highlighted: (line: Int, range: NSRange)?
    private var playLines: Set<Int> = []

    /// Marks the line being played and scrolls it into view; nil clears the mark.
    func highlight(line: Int?) {
        guard highlighted?.line != line, let layout = layoutManager, let storage = textStorage else { return }
        if let old = highlighted, NSMaxRange(old.range) <= storage.length {
            layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: old.range)
        }
        highlighted = nil
        guard let line else { return }
        var found: NSRange?
        storage.enumerateAttribute(.lineIndex, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
            if value as? Int == line { found = range; stop.pointee = true }
        }
        guard let range = found else { return }
        layout.addTemporaryAttribute(.backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(0.22), forCharacterRange: range)
        highlighted = (line, range)
        scrollRangeToVisible(range)
    }
    var lineCount = 0
    var lineEnd: (Int) -> Double = { _ in 0 }
    private var endHereLine: Int?
    var count: (String) -> Int = { _ in 0 }
    private let fixPopover = FixPopover()

    // A click with no drag, and nothing selected before it, on a transcript word: offer a fix.
    override func mouseDown(with event: NSEvent) {
        let hadSelection = selectedRange().length > 0
        super.mouseDown(with: event)  // returns after the mouse is released
        if event.clickCount == 1, selectedRange().length == 0, let onPlayFrom, let storage = textStorage,
           let layout = layoutManager, let container = textContainer {
            var p = convert(event.locationInWindow, from: nil)
            p.x -= textContainerOrigin.x; p.y -= textContainerOrigin.y
            var f: CGFloat = 0
            let i = layout.characterIndex(for: p, in: container, fractionOfDistanceBetweenInsertionPoints: &f)
            if i < storage.length, let seconds = storage.attribute(.playFrom, at: i, effectiveRange: nil) as? Double {
                onPlayFrom(seconds)
                return
            }
        }
        guard onFix != nil, event.clickCount == 1, !hadSelection, selectedRange().length == 0,
              let storage = textStorage, let layout = layoutManager, let container = textContainer else { return }
        var point = convert(event.locationInWindow, from: nil)
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y
        var fraction: CGFloat = 0
        let index = layout.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: &fraction)
        guard index < storage.length, let place = spokenSpot(at: index),
              let word = WordFix.word(at: index - place.segment.location, in: place.text) else { return }
        offer(line: place.line, rangeInLine: word, segmentStart: place.segment.location, title: "Fix this word")
    }

    // With words selected inside one line: right-click › Fix….
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        if onFix != nil, let pick = selectedPhrase() {
            let item = NSMenuItem(title: "Fix “\(pick.text)”…", action: #selector(fixSelection), keyEquivalent: "")
            item.target = self
            menu.insertItem(item, at: 0)
            menu.insertItem(.separator(), at: 1)
        }
        // Play: the selected lines, or the line under the pointer.
        if onPlay != nil {
            let selected = lineIndices(in: selectedRange())
            let pointed = pointedLine(event).map { Set([$0]) } ?? []
            playLines = selected.isEmpty ? pointed : selected
            if !playLines.isEmpty {
                let item = NSMenuItem(title: selected.isEmpty ? "Play this line" : "Play selected lines",
                                      action: #selector(playSelection), keyEquivalent: "")
                item.target = self
                menu.insertItem(item, at: 0)
                menu.insertItem(.separator(), at: 1)
            }
        }
        // Explain and Check: the selected lines, or the line under the pointer. At the top.
        if onAsk != nil {
            let selected = lineIndices(in: selectedRange())
            askLines = selected.isEmpty ? (pointedLine(event).map { Set([$0]) } ?? []) : selected
            if !askLines.isEmpty {
                let what = selected.isEmpty ? "this line" : (selected.count == 1 ? "the selected line" : "the selected lines")
                let explain = NSMenuItem(title: "Explain \(what)", action: #selector(askExplain), keyEquivalent: "")
                let check = NSMenuItem(title: "Check \(what) against the code", action: #selector(askCheck), keyEquivalent: "")
                explain.target = self
                check.target = self
                menu.insertItem(.separator(), at: 0)
                menu.insertItem(check, at: 0)
                menu.insertItem(explain, at: 0)
            }
        }
        // Delete: the selected lines, or the line or turn under the pointer (10 Dec).
        if onDelete != nil {
            let selected = lineIndices(in: selectedRange())
            let pointed = pointedLine(event)
            deleteLines = selected.isEmpty ? (pointed.map { Set([$0]) } ?? []) : selected
            deleteTurn = selected.isEmpty ? (pointed.map { Set(turnOf($0)) } ?? []) : []
            if !deleteLines.isEmpty {
                menu.addItem(.separator())
                let one = NSMenuItem(title: selected.count > 1 ? "Delete \(selected.count) lines" : (selected.isEmpty ? "Delete this line" : "Delete the selected line"),
                                     action: #selector(deleteChosen), keyEquivalent: "")
                one.target = self
                menu.addItem(one)
                if deleteTurn.count > 1 {
                    let turn = NSMenuItem(title: "Delete this turn (\(deleteTurn.count) lines)", action: #selector(deleteWholeTurn), keyEquivalent: "")
                    turn.target = self
                    menu.addItem(turn)
                }
            }
        }
        // End meeting here, on the line under the pointer (not the last one: nothing to drop).
        endHereLine = nil
        if onEndHere != nil, let layout = layoutManager, let container = textContainer {
            var point = convert(event.locationInWindow, from: nil)
            point.x -= textContainerOrigin.x
            point.y -= textContainerOrigin.y
            var fraction: CGFloat = 0
            let index = layout.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: &fraction)
            if let spot = spokenSpot(at: index), spot.line < lineCount - 1 {
                endHereLine = spot.line
                menu.addItem(.separator())
                let item = NSMenuItem(title: "End meeting here…", action: #selector(endHere), keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            }
        }
        return menu
    }

    /// An answer's marker opens its card; any other link opens as usual.
    override func clicked(onLink link: Any, at charIndex: Int) {
        if let url = link as? URL, url.scheme == "tito-answer", let id = UUID(uuidString: url.absoluteString.replacingOccurrences(of: "tito-answer:", with: "")) {
            onOpenAnswer?(id)
            return
        }
        super.clicked(onLink: link, at: charIndex)
    }

    /// Marks the turn an answer follows, through its marker, and scrolls it into view. Done once
    /// per `count`, so redrawing doesn't scroll back.
    func locate(answer: UUID, count: Int) {
        guard located?.count != count, let layout = layoutManager, let storage = textStorage else { return }
        if let old = located?.range, NSMaxRange(old) <= storage.length {
            layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: old)
        }
        var found: NSRange?
        storage.enumerateAttribute(.answerID, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
            guard value as? String == answer.uuidString,
                  let start = storage.attribute(.answerTurnStart, at: range.location, effectiveRange: nil) as? Int else { return }
            found = NSRange(location: start, length: NSMaxRange(range) - start)
            stop.pointee = true
        }
        guard let range = found else { return }
        located = (count, range)
        layout.addTemporaryAttribute(.backgroundColor, value: NSColor.findHighlightColor.withAlphaComponent(0.35), forCharacterRange: range)
        scrollRangeToVisible(range)
    }

    @objc private func askExplain() {
        if !askLines.isEmpty { onAsk?(.explain, askLines) }
    }

    @objc private func askCheck() {
        if !askLines.isEmpty { onAsk?(.check, askLines) }
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if !stillSelecting, let onSelect { onSelect(lineIndices(in: selectedRange())) }
    }

    @objc private func playSelection() {
        if !playLines.isEmpty { onPlay?(playLines) }
    }

    // Space plays the selected lines.
    @objc private func deleteChosen() { if let onDelete, !deleteLines.isEmpty { onDelete(deleteLines) } }
    @objc private func deleteWholeTurn() { if let onDelete, !deleteTurn.isEmpty { onDelete(deleteTurn) } }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, let onStop { onStop(); return }   // Esc
        // Delete or forward delete with lines selected: delete those lines (Undo brings them back).
        if event.keyCode == 51 || event.keyCode == 117, let onDelete {
            let lines = lineIndices(in: selectedRange())
            if !lines.isEmpty { onDelete(lines); return }
        }
        if event.charactersIgnoringModifiers == " ", event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
           let onPlay {
            let lines = lineIndices(in: selectedRange())
            if !lines.isEmpty { onPlay(lines); setSelectedRange(NSRange(location: selectedRange().location, length: 0)); return }
            if let onToggle { onToggle(); return }
        }
        super.keyDown(with: event)
    }

    /// The transcript lines a range of the text covers.
    private func lineIndices(in range: NSRange) -> Set<Int> {
        guard let storage = textStorage, range.length > 0, NSMaxRange(range) <= storage.length else { return [] }
        var out = Set<Int>()
        storage.enumerateAttribute(.lineIndex, in: range) { value, _, _ in
            if let i = value as? Int { out.insert(i) }
        }
        return out
    }

    /// The transcript line under the pointer, if any.
    private func pointedLine(_ event: NSEvent) -> Int? {
        guard let layout = layoutManager, let container = textContainer else { return nil }
        var point = convert(event.locationInWindow, from: nil)
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y
        var fraction: CGFloat = 0
        let index = layout.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: &fraction)
        return spokenSpot(at: index)?.line
    }

    @objc private func endHere() {
        guard let line = endHereLine, let onEndHere else { return }
        let dropped = lineCount - 1 - line
        let alert = NSAlert()
        alert.messageText = "End the meeting at \(TimeText.clock(lineEnd(line)))?"
        alert.informativeText = "The \(dropped) \(dropped == 1 ? "line" : "lines") after it, and any answers asked after it, are removed from this meeting, with its audio after that point. The full meeting is kept for 7 days: Undo trim, at the top of the meeting, brings it back."
        alert.addButton(withTitle: "End meeting here")
        alert.addButton(withTitle: "Cancel")
        guard let window else { return }
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { onEndHere(line) }
        }
    }

    @objc private func fixSelection() {
        guard let pick = selectedPhrase() else { return }
        offer(line: pick.line, rangeInLine: pick.range, segmentStart: pick.segmentStart, title: "Fix these words")
    }

    /// The selection, when it lies inside one transcript line.
    private func selectedPhrase() -> (line: Int, range: NSRange, segmentStart: Int, text: String)? {
        let range = selectedRange()
        guard range.length > 0, let place = spokenSpot(at: range.location), NSMaxRange(range) <= NSMaxRange(place.segment) else { return nil }
        let inLine = NSRange(location: range.location - place.segment.location, length: range.length)
        let text = (place.text as NSString).substring(with: inLine).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (place.line, inLine, place.segment.location, text)
    }

    /// The transcript line at a character, with where its text sits in the view.
    private func spokenSpot(at index: Int) -> (line: Int, segment: NSRange, text: String)? {
        guard let storage = textStorage, index < storage.length,
              storage.attribute(.notSpoken, at: index, effectiveRange: nil) == nil else { return nil }
        var segment = NSRange()
        guard let line = storage.attribute(.lineIndex, at: index, longestEffectiveRange: &segment,
                                           in: NSRange(location: 0, length: storage.length)) as? Int else { return nil }
        return (line, segment, (storage.string as NSString).substring(with: segment))
    }

    private func offer(line: Int, rangeInLine: NSRange, segmentStart: Int, title: String) {
        guard let layout = layoutManager, let container = textContainer, let onFix else { return }
        let original = (textStorage!.string as NSString).substring(with: NSRange(location: segmentStart + rangeInLine.location, length: rangeInLine.length))
        let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: segmentStart + rangeInLine.location, length: rangeInLine.length), actualCharacterRange: nil)
        var rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
        rect.origin.x += textContainerOrigin.x
        rect.origin.y += textContainerOrigin.y
        setSelectedRange(NSRange(location: segmentStart + rangeInLine.location, length: rangeInLine.length))
        let view = FixTextView(title: title, original: original, matches: count(original)) { [weak self] to, everywhere, future in
            self?.fixPopover.close()
            onFix(line, rangeInLine, to, everywhere, future)
        } onCancel: { [weak self] in
            self?.fixPopover.close()
        }
        fixPopover.show(view, at: rect, in: self)
    }

    override func copy(_ sender: Any?) {
        guard let storage = textStorage else { return super.copy(sender) }
        let whole = storage.string as NSString
        var spoken = ""
        for value in selectedRanges {
            storage.enumerateAttribute(.notSpoken, in: value.rangeValue) { marked, part, _ in
                if marked == nil { spoken += whole.substring(with: part) }
            }
            spoken += "\n"
        }
        let paragraphs = spoken.components(separatedBy: "\n")
        // Only part of an answer (or a label) selected: copy it as shown.
        guard paragraphs.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return super.copy(sender) }
        Clipboard.write(html: TranscriptClipboard.html(paragraphs: paragraphs), plain: TranscriptClipboard.paragraphs(paragraphs))
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let width = min(newSize.width - 2 * textContainerInset.width, 700 * Theme.scale)
        if textContainer?.size.width != width {
            textContainer?.size = NSSize(width: max(200, width), height: .greatestFiniteMagnitude)
        }
    }
}
