import TitoCore
import Darwin
import Foundation

/// Files the app and its helper share, in ~/.tito/shared (see SharedFolder), plus the
/// meetings database in the app's own container.
struct BridgeFiles {
    let requests: URL
    let answers: URL
    let commands: URL
    let status: URL
    let config: URL
    let appBeat: URL
    let log: URL
    let indexDir: URL
    let meetingsDB: URL

    var indexJSON: URL { indexDir.appendingPathComponent("index.json") }
    /// Where the helper files answered questions (see BridgeLeftovers).
    var done: URL { requests.deletingLastPathComponent().appendingPathComponent("done", isDirectory: true) }

    /// Removes every request these meetings made, and its answer, found by the meeting each
    /// request carries: notes, dismissed and trimmed-away questions, stale ones. One pass over the
    /// folders for any number of meetings. forget(questions:) still covers requests made before
    /// 11 Dec, which carry no meeting.
    func forget(meetings ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let fm = FileManager.default
        let wanted = Set(ids.map(\.uuidString))
        var found: [String] = []
        for folder in [requests, done] {
            let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            let files = names.compactMap { name -> (name: String, data: Data)? in
                let url = folder.appendingPathComponent(name)
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                      let data = try? Data(contentsOf: url) else { return nil }
                return (name, data)
            }
            for match in BridgeLeftovers.requests(of: wanted, in: files) {
                try? fm.removeItem(at: folder.appendingPathComponent(match.name))
                found.append(match.id)
            }
        }
        forget(questions: found)
    }

    /// Removes every file a question left in the bridge: its request, answer and filed copy.
    func forget(questions ids: [String]) {
        let fm = FileManager.default
        for id in ids {
            let names = BridgeLeftovers.names(for: id)
            for (folder, list) in [(requests, names.requests), (answers, names.answers), (done, names.done)] {
                for name in list { try? fm.removeItem(at: folder.appendingPathComponent(name)) }
            }
        }
    }
    var pipelineJSON: URL { indexDir.deletingLastPathComponent().appendingPathComponent("Pipeline/pipeline.json") }

    func pipelineModified() -> Date? {
        (try? pipelineJSON.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    func pipeline() -> PipelineSnapshot? {
        guard let data = try? Data(contentsOf: pipelineJSON) else { return nil }
        return try? JSONDecoder().decode(PipelineSnapshot.self, from: data)
    }

    /// What Tito's Claude Code calls have used, summarised by the helper.
    var usageJSON: URL { status.deletingLastPathComponent().appendingPathComponent("usage.json") }

    func usage() -> UsageSummary? {
        guard let data = try? Data(contentsOf: usageJSON) else { return nil }
        return try? JSONDecoder().decode(UsageSummary.self, from: data)
    }

    func repoEntry(_ name: String) -> URL {
        indexDir.appendingPathComponent("repos").appendingPathComponent(name + ".md")
    }

    static func standard() throws -> BridgeFiles {
        // Meetings stay in the app's own container; everything shared with the helper lives in
        // ~/.tito/shared, because macOS refuses the background helper inside the container.
        let docs = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let shared = URL(fileURLWithPath: SharedFolder.root(home: realHome), isDirectory: true)
        let bridge = shared.appendingPathComponent("Bridge", isDirectory: true)
        let files = BridgeFiles(
            requests: bridge.appendingPathComponent("requests", isDirectory: true),
            answers: bridge.appendingPathComponent("answers", isDirectory: true),
            commands: bridge.appendingPathComponent("commands", isDirectory: true),
            status: bridge.appendingPathComponent("status.json"),
            config: bridge.appendingPathComponent("config.json"),
            appBeat: bridge.appendingPathComponent("app.json"),
            log: bridge.appendingPathComponent("helper.log"),
            indexDir: shared.appendingPathComponent("Index", isDirectory: true),
            meetingsDB: docs.appendingPathComponent("Meetings.sqlite")
        )
        copyOldIndex(from: docs.appendingPathComponent("Index", isDirectory: true), to: files.indexDir)
        // If the app gets there first, ~/.tito starts readable only by you (21 Dec); the helper
        // makes an existing one private when it starts (config.make_private).
        try? FileManager.default.createDirectory(at: URL(fileURLWithPath: realHome + "/.tito", isDirectory: true),
                                                 withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        for folder in [files.requests, files.answers, files.commands, files.indexDir] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return files
    }

    /// Before 26 Nov the index lived in the app's container. Copy it across once, so the 18
    /// repo entries don't have to be rebuilt. The old copy is left where it was.
    private static func copyOldIndex(from old: URL, to new: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: old.appendingPathComponent("index.json").path),
              !fm.fileExists(atPath: new.appendingPathComponent("index.json").path) else { return }
        try? fm.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: new.path) {
            for name in (try? fm.contentsOfDirectory(atPath: old.path)) ?? [] {
                try? fm.copyItem(at: old.appendingPathComponent(name), to: new.appendingPathComponent(name))
            }
        } else {
            try? fm.copyItem(at: old, to: new)
        }
    }

    /// The user's real home folder. Inside the sandbox, NSHomeDirectory() points at the container.
    static var realHome: String {
        guard let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir else { return NSHomeDirectory() }
        return String(cString: dir)
    }

    /// Writes JSON under a temporary name, then moves it into place, so the helper never
    /// reads half a file. Readable only by you (21 Dec): a saved API key passes through one of
    /// these on its way to the Keychain, and requests hold meeting text.
    func write<T: Encodable>(_ value: T, to url: URL) throws {
        let data = try JSONEncoder().encode(value)
        let temp = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".partial")
        try? FileManager.default.removeItem(at: temp)
        guard FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: temp.path])
        }
        // A plain rename, atomic, keeping the new file's permissions: replaceItemAt kept the old
        // file's, so files from before 21 Dec stayed readable by everyone.
        guard rename(temp.path, url.path) == 0 else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
    }

    /// Hands a request to the helper, marked with the meeting it's about (see forget(meetings:)).
    func submit(_ request: AskRequest, meeting: UUID) throws {
        var request = request
        request.meeting = meeting.uuidString
        try write(request, to: requests.appendingPathComponent(request.id + ".json"))
    }

    /// Asks the helper to re-read one repo now (or all, with nil).
    func requestRefresh(repo: String?) throws {
        struct Command: Encodable { let command = "refresh"; let repo: String? }
        try write(Command(repo: repo), to: commands.appendingPathComponent(UUID().uuidString + ".json"))
    }

    /// What the helper knows about each answering agent (never a key).
    var agentsJSON: URL { status.deletingLastPathComponent().appendingPathComponent("agents.json") }

    func providerStatuses() -> [String: ProviderStatus] {
        guard let data = try? Data(contentsOf: agentsJSON) else { return [:] }
        return ProviderStatuses.decode(data)
    }

    /// Hands an API key to the helper, which stores it in the Keychain and deletes this file at
    /// once (an empty key removes it). The key is never written anywhere else.
    func saveKey(_ key: String, for provider: String) throws {
        struct Command: Encodable { let command = "setKey"; let provider: String; let key: String }
        try write(Command(provider: provider, key: key), to: commands.appendingPathComponent(UUID().uuidString + ".json"))
    }

    /// Asks the helper to start a provider's agent and list its models (costs nothing).
    func checkProvider(_ provider: String) throws {
        struct Command: Encodable { let command = "checkProvider"; let provider: String }
        try write(Command(provider: provider), to: commands.appendingPathComponent(UUID().uuidString + ".json"))
    }

    /// What the helper's installer found (Apple's tools, when it ran, from which Tito), 7 Dec.
    var installCheckJSON: URL { status.deletingLastPathComponent().appendingPathComponent("install-check.json") }

    func installCheck() -> InstallCheck? {
        guard let data = try? Data(contentsOf: installCheckJSON) else { return nil }
        return try? JSONDecoder().decode(InstallCheck.self, from: data)
    }

    /// The last line the background helper wrote to its error output (~/.tito/helper.err), for
    /// "Tito's helper hasn't started". Only the end of the file is read.
    func helperLastError() -> String? {
        let url = URL(fileURLWithPath: Self.realHome + "/.tito/helper.err")
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 4096 ? size - 4096 : 0)
        guard let data = try? handle.readToEnd(), let text = String(data: data, encoding: .utf8) else { return nil }
        let last = text.split(whereSeparator: \.isNewline).last.map { $0.trimmingCharacters(in: .whitespaces) }
        return last.flatMap { $0.isEmpty ? nil : String($0.prefix(240)) }
    }

    /// Setup's Allow access: asks the helper to read the repos folder now, so macOS asks the user
    /// about Tito's access while they're looking at setup.
    func checkRepos() throws {
        struct Command: Encodable { let command = "checkRepos" }
        try write(Command(), to: commands.appendingPathComponent(UUID().uuidString + ".json"))
    }

    /// Asks the helper to remove itself: its background item, and with removeData it moves all
    /// of ~/.tito (repo copies, agent folders, logs) to the Bin. Meetings in ~/Documents/Tito are never
    /// touched. Used by Turn off answers and Uninstall Tito… (bridge/removal.py).
    func uninstall(removeData: Bool) throws {
        struct Command: Encodable { let command = "uninstall"; let removeData: Bool }
        try write(Command(removeData: removeData), to: commands.appendingPathComponent(UUID().uuidString + ".json"))
    }

    /// Commands the helper hasn't taken yet (it takes each within half a second while running).
    func pendingCommands() -> Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: commands.path)) ?? []
        return names.filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }.count
    }

    /// Asks the helper to read the pull-request pipeline from GitHub now.
    func requestPipelineRefresh() throws {
        struct Command: Encodable { let command = "refreshPipeline" }
        try write(Command(), to: commands.appendingPathComponent(UUID().uuidString + ".json"))
    }

    func answer(for id: String) -> AskAnswer? {
        guard let data = try? Data(contentsOf: answers.appendingPathComponent(id + ".json")) else { return nil }
        return try? JSONDecoder().decode(AskAnswer.self, from: data)
    }

    func bridgeStatus() -> BridgeStatus? {
        guard let data = try? Data(contentsOf: status) else { return nil }
        return try? JSONDecoder().decode(BridgeStatus.self, from: data)
    }

    func indexModified() -> Date? {
        (try? indexJSON.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    func index() -> [RepoIndexEntry] {
        guard let data = try? Data(contentsOf: indexJSON) else { return [] }
        return (try? JSONDecoder().decode([RepoIndexEntry].self, from: data)) ?? []
    }

    func helperLogTail(lines: Int = 200) -> String {
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return "" }
        return text.split(separator: "\n", omittingEmptySubsequences: false).suffix(lines).joined(separator: "\n")
    }
}
