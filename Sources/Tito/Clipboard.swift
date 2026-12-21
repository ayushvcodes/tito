import AppKit
import TitoCore

/// Puts text on the clipboard twice: HTML, so Slack and mail keep bold names and paragraphs,
/// and plain text for everything else.
enum Clipboard {
    static func write(html: String, plain: String) {
        let item = NSPasteboardItem()
        item.setString(html, forType: .html)
        item.setString(plain, forType: .string)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }

    static func write(_ turns: [CopiedTurn]) {
        guard !turns.isEmpty else { return }
        write(html: TranscriptClipboard.html(turns), plain: TranscriptClipboard.plain(turns))
    }
}
