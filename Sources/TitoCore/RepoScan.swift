import Foundation

/// What setup finds in the repos folder you pick, by the helper's rules (bridge/indexer.py,
/// candidate_folders and discover), so the count on screen is what gets indexed (5 Dec):
/// git folders in the folder and one level down, not inside a repo, not hidden, and only
/// those whose origin is on GitHub. Several clones of one repo count once.
///
/// The app can't run git (sandboxed), so it reads each repo's .git/config itself.
public struct RepoScan: Equatable, Sendable {
    /// GitHub repos found, "owner/name", sorted by name.
    public let repos: [String]
    /// Git folders left out because their origin isn't on GitHub (or they have none), by folder name.
    public let skipped: [String]

    public static func scan(_ root: URL) -> RepoScan {
        var slugs = Set<String>()
        var skipped: [String] = []
        for folder in candidates(root) {
            if let slug = originSlug(folder) { slugs.insert(slug) } else { skipped.append(folder.lastPathComponent) }
        }
        return RepoScan(repos: slugs.sorted { ($0.split(separator: "/").last ?? "") < ($1.split(separator: "/").last ?? "") },
                        skipped: skipped.sorted())
    }

    /// "api, web, billing and 3 more"
    public func names(max: Int = 4) -> String {
        let short = repos.map { String($0.split(separator: "/").last ?? "") }
        guard short.count > max else { return Self.list(short) }
        return short.prefix(max).joined(separator: ", ") + " and \(short.count - max) more"
    }

    static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: ""
        case 1: items[0]
        default: items.dropLast().joined(separator: ", ") + " and " + items.last!
        }
    }

    static func candidates(_ root: URL) -> [URL] {
        var out: [URL] = []
        for entry in children(root) {
            if isRepo(entry) { out.append(entry); continue }
            out += children(entry).filter(isRepo)
        }
        return out
    }

    private static func children(_ folder: URL) -> [URL] {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        return names.filter { !$0.hasPrefix(".") }.map { folder.appendingPathComponent($0) }.filter {
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: $0.path, isDirectory: &isDir) && isDir.boolValue
        }
    }

    private static func isRepo(_ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path)
    }

    /// The GitHub "owner/name" of the folder's origin, from its git config. A worktree's .git is
    /// a file pointing at its repository; its config is in that repository's common folder.
    static func originSlug(_ folder: URL) -> String? {
        var gitDir = folder.appendingPathComponent(".git")
        if let pointer = try? String(contentsOf: gitDir, encoding: .utf8), pointer.hasPrefix("gitdir:") {
            let path = pointer.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
            gitDir = path.hasPrefix("/") ? URL(fileURLWithPath: path) : folder.appendingPathComponent(path)
            if let common = try? String(contentsOf: gitDir.appendingPathComponent("commondir"), encoding: .utf8) {
                let c = common.trimmingCharacters(in: .whitespacesAndNewlines)
                gitDir = c.hasPrefix("/") ? URL(fileURLWithPath: c) : gitDir.appendingPathComponent(c)
            }
        }
        guard let config = try? String(contentsOf: gitDir.appendingPathComponent("config"), encoding: .utf8) else { return nil }
        var inOrigin = false
        for raw in config.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { inOrigin = line.replacingOccurrences(of: " ", with: "") == "[remote\"origin\"]"; continue }
            guard inOrigin, line.hasPrefix("url") else { continue }
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == "url" else { continue }
            return slug(fromURL: parts[1].trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    /// The same pattern as the helper's GITHUB in indexer.py.
    static func slug(fromURL url: String) -> String? {
        let pattern = #"^(?:https://github\.com/|git@github\.com:)([^/]+/[^/]+?)(?:\.git)?/?$"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)),
              let r = Range(m.range(at: 1), in: url) else { return nil }
        return String(url[r])
    }
}
