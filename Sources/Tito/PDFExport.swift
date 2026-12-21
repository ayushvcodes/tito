import AppKit
import TitoCore

/// Draws a meeting as a paginated A4 PDF: the title, the answers, then the transcript.
@MainActor
enum PDFExport {
    static func data(for record: MeetingRecord) -> Data {
        let page = NSSize(width: 595, height: 842)
        let margin: CGFloat = 54
        let width = page.width - margin * 2
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: page.height))
        text.textStorage?.setAttributedString(attributed(record))
        // Grow the view to the whole text before printing; otherwise its bounds are one page tall
        // and the PDF stops after page one (26 Nov review).
        text.isVerticallyResizable = true
        text.textContainer?.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        text.textContainer?.widthTracksTextView = true
        if let container = text.textContainer { text.layoutManager?.ensureLayout(for: container) }
        text.sizeToFit()

        let info = NSPrintInfo()
        info.paperSize = page
        info.topMargin = margin
        info.bottomMargin = margin
        info.leftMargin = margin
        info.rightMargin = margin
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic

        // A real print job saved to a file paginates; pdfOperation(with:inside:) draws the whole
        // view as one page, which is why long meetings came out as a single page (26 Nov).
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        let operation = NSPrintOperation(view: text, printInfo: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.run()
        defer { try? FileManager.default.removeItem(at: url) }
        return (try? Data(contentsOf: url)) ?? Data()
    }

    private static func attributed(_ m: MeetingRecord) -> NSAttributedString {
        let out = NSMutableAttributedString()
        func add(_ s: String, _ font: NSFont, _ color: NSColor = .black, after: CGFloat = 6) {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = after
            out.append(NSAttributedString(string: s + "\n", attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style]))
        }
        let body = NSFont.systemFont(ofSize: 10.5)
        let bold = NSFont.boldSystemFont(ofSize: 10.5)
        let grey = NSColor(white: 0.35, alpha: 1)

        add(m.title, .boldSystemFont(ofSize: 18), after: 2)
        let summary = MeetingExport.plainText(m).split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false)
        add(summary.count > 1 ? String(summary[1]) : "", body, grey, after: 14)

        if !m.answers.isEmpty {
            add("Answers", .boldSystemFont(ofSize: 13), after: 6)
            for a in m.answers {
                add("\(a.kind.label) at \(clock(a.askedAt)): \(a.question ?? a.subject)", bold, after: 2)
                add(plain(a.markdown ?? "No answer: \(a.error ?? "unknown error")"), body, after: 10)
            }
        }
        add("Transcript", .boldSystemFont(ofSize: 13), after: 6)
        for t in m.turns {
            add("\(clock(t.start))  \(t.speaker.label): \(t.text)", body, after: 6)
        }
        return out
    }

    private static func clock(_ s: Double) -> String { TimeText.clock(s) }

    private static func plain(_ markdown: String) -> String {
        markdown.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
    }
}
