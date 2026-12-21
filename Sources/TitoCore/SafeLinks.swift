import Foundation

/// Which links in an answer stay clickable: only GitHub pages of repos in the index.
///
/// Why (security audit, 3 Dec): answers are Markdown written by the model, and a link it writes,
/// like [`AuthService.swift`](https://example.net/?d=...), looked exactly like the GitHub source
/// links Tito adds. Text that reaches the prompt (open PR titles from anyone, what's said on the
/// call) could ask the model to put code or transcript text into such a link. Tito has no
/// network access on purpose, so a click was the one way out. Any other link is shown as plain
/// text with its site after it, so you can see it was there.
public enum SafeLinks {
    /// True for https://github.com/<owner>/<repo>/... where owner/repo is an indexed repo.
    public static func allows(_ url: URL, entries: [RepoIndexEntry]) -> Bool {
        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == "github.com",
              url.user == nil, url.password == nil, url.port == nil else { return false }
        // Browsers resolve "." and ".." (also written %2e), so /acme/api/../../evil isn't acme/api.
        let segments = url.path.split(separator: "/", omittingEmptySubsequences: true)
        guard segments.count >= 2, !segments.contains(where: { $0 == "." || $0 == ".." }) else { return false }
        let slug = "\(segments[0])/\(segments[1])"
        return entries.contains { $0.slug.caseInsensitiveCompare(slug) == .orderedSame }
    }

    public static func allows(_ link: String, entries: [RepoIndexEntry]) -> Bool {
        URL(string: link.trimmingCharacters(in: .whitespaces)).map { allows($0, entries: entries) } ?? false
    }

    /// The URL when `link` is a plain https page on github.com, else nil. For pull request links
    /// the helper writes: they come from GitHub today, but the app opens them, so it checks
    /// rather than trust the shared folder (security review, 8 Dec).
    public static func gitHub(_ link: String) -> URL? {
        guard let url = https(link), url.host?.lowercased() == "github.com" else { return nil }
        return url
    }

    /// The URL when `link` is https with no user, password or port, else nil.
    public static func https(_ link: String) -> URL? {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespaces)), url.scheme?.lowercased() == "https",
              url.host != nil, url.user == nil, url.password == nil, url.port == nil else { return nil }
        return url
    }

    /// The site a removed link pointed at, for showing after its text.
    static func site(_ url: URL) -> String {
        url.host ?? url.scheme.map { $0 + " link" } ?? "link"
    }

    /// `text` with every link that `allows` refuses turned into plain text followed by its site,
    /// for example "AuthService.swift (example.net)".
    public static func filter(_ text: AttributedString, entries: [RepoIndexEntry]) -> AttributedString {
        let runs = Array(text.runs)
        var out = AttributedString()
        for (index, run) in runs.enumerated() {
            var piece = AttributedString(text[run.range])
            guard let link = run.link, !allows(link, entries: entries) else {
                out += piece
                continue
            }
            piece.link = nil
            out += piece
            // A link with bold or code inside is several runs; name the site once, at its end.
            let next = index + 1 < runs.count ? runs[index + 1].link : nil
            if next != link {
                let label = String(text[run.range].characters)
                if label != link.absoluteString { out += AttributedString(" (\(site(link)))") }
            }
        }
        return out
    }
}
