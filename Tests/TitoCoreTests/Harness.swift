// A minimal test runner, because this Mac's Command Line Tools ship a Swift Testing
// framework that doesn't match its own macro plugin, and no XCTest. Replace with
// Swift Testing once Xcode or a matching toolchain is installed.

struct TestCase: Sendable {
    let suite: String
    let name: String
    let body: @Sendable () throws -> Void

    init(_ suite: String, _ name: String, _ body: @escaping @Sendable () throws -> Void) {
        self.suite = suite
        self.name = name
        self.body = body
    }
}

nonisolated(unsafe) private var failures: [String] = []

func expect(_ condition: @autoclosure () throws -> Bool, _ note: String = "", file: StaticString = #fileID, line: UInt = #line) {
    do {
        if try !condition() { failures.append("\(file):\(line) expectation failed \(note)") }
    } catch {
        failures.append("\(file):\(line) threw \(error) \(note)")
    }
}

func approx(_ a: Double, _ b: Double, tolerance: Double = 1e-9) -> Bool {
    abs(a - b) <= tolerance
}

@main
struct Runner {
    static func main() {
        let all = transcriptStoreTests + latencyMeterTests + sessionReportTests + audioLevelTests + askTests + pointerTests
            + shortcutTests + meetingTests + repoDocumentTests + helperStatusTests + repoCommitTests + sharedFolderTests + pipelineTests + answerFormatTests + spokenTextTests + meetingAudioTests + gitHubPeopleTests + usageTests + transcriptClipboardTests + transcriptFixTests + transcriptRemovalTests + meetingNotesTests + callEndTests + providerTests + repeatsTests + savedAskTests + repoScanTests + answersChecklistTests + setupProgressTests + agentChecksTests + echoPolicyTests + modelAndReposTests + refreshTimesTests
        var failed = 0
        for test in all {
            failures = []
            do { try test.body() } catch { failures.append("threw \(error)") }
            if failures.isEmpty {
                print("✔ \(test.suite): \(test.name)")
            } else {
                failed += 1
                print("✘ \(test.suite): \(test.name)")
                failures.forEach { print("    \($0)") }
            }
        }
        print("\n\(all.count - failed) passed, \(failed) failed, \(all.count) total")
        if failed > 0 { exit(1) }
    }
}

#if canImport(Darwin)
import Darwin
#endif
