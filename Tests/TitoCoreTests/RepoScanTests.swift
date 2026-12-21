import Foundation
@testable import TitoCore

private let suite = "RepoScan"

/// A folder with a git config naming `url` as origin (nil: no origin), as `git init` leaves it.
private func repo(_ root: URL, _ path: String, _ url: String?) throws {
    let git = root.appendingPathComponent(path).appendingPathComponent(".git")
    try FileManager.default.createDirectory(at: git, withIntermediateDirectories: true)
    var config = "[core]\n\trepositoryformatversion = 0\n"
    if let url { config += "[remote \"origin\"]\n\turl = \(url)\n\tfetch = +refs/heads/*:refs/remotes/origin/*\n" }
    try config.write(to: git.appendingPathComponent("config"), atomically: true, encoding: .utf8)
}

private func tempRoot() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("reposcan-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

let repoScanTests: [TestCase] = [
    TestCase(suite, "finds repos at the top and one level down, like the helper") {
        let root = try tempRoot()
        try repo(root, "api", "https://github.com/acme/api.git")
        try repo(root, "work/web", "git@github.com:acme/web.git")
        try repo(root, "work/deep/too-far", "https://github.com/acme/too-far.git")
        try repo(root, "api/vendored", "https://github.com/acme/vendored.git")
        try repo(root, ".hidden", "https://github.com/acme/hidden.git")
        try repo(root, "local-only", nil)
        try repo(root, "gitlab", "https://gitlab.com/acme/gl.git")
        let scan = RepoScan.scan(root)
        expect(scan.repos == ["acme/api", "acme/web"], "\(scan.repos)")
        expect(scan.skipped == ["gitlab", "local-only"], "\(scan.skipped)")
    },

    TestCase(suite, "clones of one repo count once") {
        let root = try tempRoot()
        try repo(root, "api", "https://github.com/acme/api.git")
        try repo(root, "api-2", "https://github.com/acme/api")
        expect(RepoScan.scan(root).repos == ["acme/api"])
    },

    TestCase(suite, "a worktree is read through its pointer to the repository") {
        let root = try tempRoot()
        try repo(root, "api", "https://github.com/acme/api.git")
        let main = root.appendingPathComponent("api/.git")
        let wt = main.appendingPathComponent("worktrees/api-fix")
        try FileManager.default.createDirectory(at: wt, withIntermediateDirectories: true)
        try "../..\n".write(to: wt.appendingPathComponent("commondir"), atomically: true, encoding: .utf8)
        let folder = root.appendingPathComponent("api-fix")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "gitdir: \(wt.path)\n".write(to: folder.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        expect(RepoScan.originSlug(folder) == "acme/api", RepoScan.originSlug(folder) ?? "nil")
    },

    TestCase(suite, "GitHub URLs only, in the helper's forms") {
        expect(RepoScan.slug(fromURL: "https://github.com/acme/api.git") == "acme/api")
        expect(RepoScan.slug(fromURL: "git@github.com:acme/api.git") == "acme/api")
        expect(RepoScan.slug(fromURL: "https://github.com/acme/api/") == "acme/api")
        expect(RepoScan.slug(fromURL: "https://gitlab.com/acme/api.git") == nil)
    },

    TestCase(suite, "names: up to four, then how many more") {
        let few = RepoScan(repos: ["a/api", "a/web"], skipped: [])
        expect(few.names() == "api and web", few.names())
        let many = RepoScan(repos: ["a/a1", "a/a2", "a/a3", "a/a4", "a/a5", "a/a6"], skipped: [])
        expect(many.names() == "a1, a2, a3, a4 and 2 more", many.names())
    },
]
