import Foundation

/// How a Check came out, overall. Shown as a symbol plus words, never colour alone.
public enum Verdict: String, Sendable, Equatable, CaseIterable {
    case matches
    case doesntMatch
    case partly
    case cantTell

    public var label: String {
        switch self {
        case .matches: "Matches"
        case .doesntMatch: "Doesn't match"
        case .partly: "Partly matches"
        case .cantTell: "Can't tell"
        }
    }

    /// Reads a verdict from the start of a line: "Doesn't match: the client moved…".
    static func leading(_ text: String) -> Verdict? {
        let t = text.lowercased().replacingOccurrences(of: "’", with: "'")
        if t.hasPrefix("doesn't match") || t.hasPrefix("does not match") || t.hasPrefix("don't match") { return .doesntMatch }
        if t.hasPrefix("partly") || t.hasPrefix("partially") { return .partly }
        if t.hasPrefix("can't tell") || t.hasPrefix("cannot tell") || t.hasPrefix("can not tell") { return .cantTell }
        if t.hasPrefix("matches") || t.hasPrefix("match") { return .matches }
        return nil
    }
}

/// A Markdown answer split into blocks the app can lay out: bullets with a hanging indent,
/// and paragraphs. Inline styling (bold, code, links) stays in each block's text.
public enum MarkdownBlocks {
    public enum Block: Sendable, Equatable {
        case paragraph(String)
        case bullet(String)
    }

    public static func parse(_ markdown: String) -> [Block] {
        var blocks: [Block] = []
        for raw in markdown.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if let text = bulletText(line) {
                blocks.append(.bullet(text))
            } else if raw.hasPrefix("  "), case .bullet(let text)? = blocks.last {
                blocks[blocks.count - 1] = .bullet(text + " " + line)  // a wrapped bullet continues
            } else {
                blocks.append(.paragraph(stripHeading(line)))
            }
        }
        return blocks
    }

    static func bulletText(_ line: String) -> String? {
        for marker in ["- ", "* ", "• "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
        }
        // "1. text"
        if let dot = line.firstIndex(of: "."), line[..<dot].allSatisfy(\.isNumber), !line[..<dot].isEmpty,
           line[line.index(after: dot)...].hasPrefix(" ") {
            return String(line[line.index(dot, offsetBy: 2)...])
        }
        return nil
    }

    static func stripHeading(_ line: String) -> String {
        var l = Substring(line)
        while l.hasPrefix("#") { l = l.dropFirst() }
        return l.trimmingCharacters(in: .whitespaces)
    }

    /// The text without Markdown punctuation: no **, no backticks, link text kept.
    public static func plain(_ inline: String) -> String {
        var s = inline.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        // [text](url) -> text
        while let open = s.range(of: "["), let mid = s.range(of: "](", range: open.upperBound..<s.endIndex),
              let close = s.range(of: ")", range: mid.upperBound..<s.endIndex) {
            s.replaceSubrange(open.lowerBound..<close.upperBound, with: s[open.upperBound..<mid.lowerBound])
        }
        return s
    }
}

/// What an answer leads with: its verdict (for Check) and a one-line headline, then the rest.
public struct AnswerSummary: Sendable, Equatable {
    public let verdict: Verdict?
    /// One plain line: the answer's own first line when it wrote one, else nil.
    public let headline: String?
    /// The blocks after the headline.
    public let blocks: [MarkdownBlocks.Block]

    /// The helper asks for a first line that is a headline (for Check, starting with the
    /// verdict). Older answers start straight with bullets; then the Check verdict is read
    /// from the bullets: any "Doesn't match" wins, all "Matches" is a match, a mix is partly.
    public static func make(markdown: String, kind: AskRequest.Kind) -> AnswerSummary {
        var blocks = MarkdownBlocks.parse(markdown)
        var headline: String?
        if case .paragraph(let first)? = blocks.first {
            headline = MarkdownBlocks.plain(first)
            blocks.removeFirst()
        }
        guard kind == .check else { return AnswerSummary(verdict: nil, headline: headline, blocks: blocks) }

        if let headline, let v = Verdict.leading(headline) {
            return AnswerSummary(verdict: v, headline: trimVerdict(headline), blocks: blocks)
        }
        let found = blocks.compactMap { block -> Verdict? in
            if case .bullet(let text) = block { return Verdict.leading(MarkdownBlocks.plain(text)) }
            return nil
        }
        let verdict: Verdict?
        if found.isEmpty { verdict = nil }
        else if found.contains(.doesntMatch) { verdict = .doesntMatch }
        else if found.allSatisfy({ $0 == .matches }) { verdict = .matches }
        else if found.contains(.matches) || found.contains(.partly) { verdict = .partly }
        else { verdict = .cantTell }
        return AnswerSummary(verdict: verdict, headline: headline, blocks: blocks)
    }

    /// "Doesn't match: the client moved" -> "The client moved"; just "Doesn't match." -> nil.
    static func trimVerdict(_ line: String) -> String? {
        guard Verdict.leading(line) != nil else { return line }
        let words = ["doesn't match", "does not match", "don't match", "partly matches", "partially matches", "partly",
                     "partially", "can't tell", "cannot tell", "can not tell", "matches", "match"]
        let lower = line.lowercased().replacingOccurrences(of: "’", with: "'")
        guard let w = words.first(where: { lower.hasPrefix($0) }) else { return line }
        var rest = String(line.dropFirst(w.count)).trimmingCharacters(in: .whitespaces)
        while let c = rest.first, ".:,;—–-".contains(c) { rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces) }
        guard !rest.isEmpty else { return nil }
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }

    /// One line for a folded answer: the verdict and headline, or the first point.
    public var oneLine: String? {
        let first: String? = blocks.first.map {
            switch $0 { case .bullet(let t), .paragraph(let t): MarkdownBlocks.plain(t) }
        }
        switch (verdict, headline) {
        case (let v?, let h?): return "\(v.label): \(h)"
        case (let v?, nil): return v.label
        case (nil, let h?): return h
        case (nil, nil): return first
        }
    }
}

/// What Copy puts on the clipboard: rich text (HTML) for Slack and mail, and plain text.
public enum AnswerClipboard {
    public static func plain(_ markdown: String) -> String {
        MarkdownBlocks.parse(markdown).map {
            switch $0 {
            case .bullet(let t): "• " + MarkdownBlocks.plain(t)
            case .paragraph(let t): MarkdownBlocks.plain(t)
            }
        }.joined(separator: "\n")
    }

    /// Links stay links only when SafeLinks allows them (GitHub pages of indexed repos).
    public static func html(_ markdown: String, entries: [RepoIndexEntry]) -> String {
        var out = ""
        var inList = false
        for block in MarkdownBlocks.parse(markdown) {
            switch block {
            case .bullet(let t):
                if !inList { out += "<ul>"; inList = true }
                out += "<li>" + inlineHTML(t, entries: entries) + "</li>"
            case .paragraph(let t):
                if inList { out += "</ul>"; inList = false }
                out += "<p>" + inlineHTML(t, entries: entries) + "</p>"
            }
        }
        if inList { out += "</ul>" }
        return out
    }

    /// **bold**, `code` and [text](url) to HTML, everything else escaped. A link SafeLinks
    /// refuses becomes its text followed by its site.
    static func inlineHTML(_ text: String, entries: [RepoIndexEntry]) -> String {
        var out = ""
        var bold = false, code = false
        var i = text.startIndex
        while i < text.endIndex {
            let rest = text[i...]
            if rest.hasPrefix("**") {
                out += bold ? "</b>" : "<b>"; bold.toggle(); i = text.index(i, offsetBy: 2); continue
            }
            if rest.hasPrefix("`") {
                out += code ? "</code>" : "<code>"; code.toggle(); i = text.index(after: i); continue
            }
            if rest.hasPrefix("["), let mid = rest.range(of: "]("), let close = rest.range(of: ")", range: mid.upperBound..<rest.endIndex) {
                let label = String(rest[rest.index(after: rest.startIndex)..<mid.lowerBound])
                let url = String(rest[mid.upperBound..<close.lowerBound])
                if SafeLinks.allows(url, entries: entries) {
                    out += "<a href=\"\(escape(url))\">" + inlineHTML(label, entries: entries) + "</a>"
                } else {
                    let site = URL(string: url).map(SafeLinks.site) ?? "link"
                    out += inlineHTML(label, entries: entries) + " (" + escape(site) + ")"
                }
                i = close.upperBound; continue
            }
            out += escape(String(text[i]))
            i = text.index(after: i)
        }
        if code { out += "</code>" }
        if bold { out += "</b>" }
        return out
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// Turns `repo/path/to/file` (optionally `:line`) in an answer into a link to that file on
/// GitHub, at the exact commit the repo index describes, shown by the file's name alone.
/// The app opens it only when clicked.
public enum SourceLinks {
    public static func linkify(_ markdown: String, entries: [RepoIndexEntry]) -> String {
        guard !entries.isEmpty else { return markdown }
        var out = ""
        var rest = Substring(markdown)
        while let open = rest.firstIndex(of: "`") {
            let afterOpen = rest.index(after: open)
            guard let close = rest[afterOpen...].firstIndex(of: "`") else { break }
            let code = String(rest[afterOpen..<close])
            // Already inside a link ("[`x`](url)"): leave it.
            let insideLink = open > rest.startIndex && rest[rest.index(before: open)] == "["
            out += rest[..<open]
            if !insideLink, let url = url(for: code, entries: entries) {
                // Show the file's name (and line); the link carries the full path and commit.
                let name = code.split(separator: "/").last.map(String.init) ?? code
                out += "[`\(name)`](\(url))"
            } else {
                out += "`\(code)`"
            }
            rest = rest[rest.index(after: close)...]
        }
        return out + rest
    }

    public static func url(for code: String, entries: [RepoIndexEntry]) -> String? {
        let parts = code.split(separator: "/", maxSplits: 1)
        guard parts.count == 2, !code.contains(" "),
              let entry = entries.first(where: { $0.name.caseInsensitiveCompare(String(parts[0])) == .orderedSame }) else { return nil }
        var path = String(parts[1])
        var anchor = ""
        if let colon = path.lastIndex(of: ":") {
            let line = path[path.index(after: colon)...]
            if !line.isEmpty, line.allSatisfy(\.isNumber) { anchor = "#L\(line)"; path = String(path[..<colon]) }
        }
        let ref = entry.sha ?? entry.branch ?? "dev"
        return "https://github.com/\(entry.slug)/blob/\(ref)/\(path)\(anchor)"
    }
}

/// Times and lengths as people read them, at their real precision.
public enum TimeText {
    /// "0:42", "12:05", "1:02:10".
    public static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// How far back a quick question looks: "15 seconds", "1 minute", "2 minutes".
    public static func span(_ seconds: Double) -> String {
        let s = Int(seconds)
        if s >= 60, s % 60 == 0 { return s == 60 ? "1 minute" : "\(s / 60) minutes" }
        return s == 1 ? "1 second" : "\(s) seconds"
    }
}
