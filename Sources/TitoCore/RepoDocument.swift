/// A repo's index entry (`Index/repos/<name>.md`), split into sections so the app can
/// show it with native controls instead of a web view.
public struct RepoDocument: Sendable, Equatable {
    public enum Block: Sendable, Equatable {
        case paragraph(String)
        case bullet(String)
    }

    public struct Section: Sendable, Equatable {
        public let heading: String
        public var blocks: [Block]
    }

    public private(set) var title: String?
    public private(set) var sections: [Section] = []

    public init(markdown: String) {
        var paragraph: [String] = []

        func flush() {
            guard !paragraph.isEmpty, !sections.isEmpty else { paragraph = []; return }
            sections[sections.count - 1].blocks.append(.paragraph(paragraph.joined(separator: " ")))
            paragraph = []
        }

        for raw in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") {
                flush()
                sections.append(Section(heading: String(line.dropFirst(3)), blocks: []))
            } else if line.hasPrefix("# ") {
                flush()
                if title == nil { title = String(line.dropFirst(2)) }
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                flush()
                if !sections.isEmpty { sections[sections.count - 1].blocks.append(.bullet(String(line.dropFirst(2)))) }
            } else if line.isEmpty {
                flush()
            } else if raw.hasPrefix("  "), case .bullet(let text)? = sections.last?.blocks.last {
                // An indented line continues the bullet above it.
                sections[sections.count - 1].blocks[sections[sections.count - 1].blocks.count - 1] = .bullet(text + " " + line)
            } else {
                paragraph.append(line)
            }
        }
        flush()
    }
}
