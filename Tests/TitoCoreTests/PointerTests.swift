import Foundation
import Foundation
@testable import TitoCore

private let suite = "Pointers"

private let entries = [
    RepoIndexEntry(name: "acme-api", slug: "acme-co/acme-api",
                   aliases: ["orders API", "the API"], oneLine: "API server for orders.", updatedAt: nil),
    RepoIndexEntry(name: "acme-web", slug: "acme-co/acme-web",
                   aliases: ["Harbor", "CartRunner", "Store Hub"], oneLine: "The CartRunner web app.", updatedAt: nil),
    RepoIndexEntry(name: "acme-mocks", slug: "acme-co/acme-mocks",
                   aliases: ["PayLedger mock", "qa", "mocks"], oneLine: "Fake payment services for tests.", updatedAt: nil),
]

let pointerTests: [TestCase] = [
    TestCase(suite, "a repo is found by an alias, ignoring case") {
        let m = PointerMatcher(entries: entries)
        expect(m.matches(in: "I'm still on the invoices endpoint in harbor.").map(\.name) == ["acme-web"])
    },

    TestCase(suite, "speech-to-text spacing doesn't matter: 'cart runner' and 'store-hub' still match") {
        let m = PointerMatcher(entries: entries)
        expect(m.matches(in: "the cart runner panel").map(\.name) == ["acme-web"])
        expect(m.matches(in: "it's in store-hub").map(\.name) == ["acme-web"])
    },

    TestCase(suite, "the repo's own name matches too, written with spaces") {
        let m = PointerMatcher(entries: entries)
        expect(m.matches(in: "check the acme mocks").map(\.name) == ["acme-mocks"])
    },

    TestCase(suite, "an alias must match whole words, so 'harbor' doesn't fire inside 'harbored'") {
        let m = PointerMatcher(entries: entries)
        expect(m.matches(in: "the boat was harbored").isEmpty)
    },

    TestCase(suite, "aliases shorter than three letters are ignored, so 'qa' never fires") {
        let m = PointerMatcher(entries: entries)
        expect(m.matches(in: "we need more qa").isEmpty)
    },

    TestCase(suite, "each repo appears once per line, in order of first mention") {
        let m = PointerMatcher(entries: entries)
        let names = m.matches(in: "Harbor calls the orders API, and Harbor retries.").map(\.name)
        expect(names == ["acme-web", "acme-api"], "\(names)")
    },

    // Seen in a real index: a repo named after a common word, "the app", "the platform".
    TestCase(suite, "generic nicknames never fire: 'the …' phrases and single lowercase words") {
        let generic = [
            RepoIndexEntry(name: "ready-api", slug: "o/ready-api", aliases: ["ready", "ready()", "ready API"], oneLine: "", updatedAt: nil),
            RepoIndexEntry(name: "acme-web", slug: "o/acme-web", aliases: ["the app", "Harbor"], oneLine: "", updatedAt: nil),
        ]
        let m = PointerMatcher(entries: generic)
        expect(m.matches(in: "we're ready to ship it in the app").isEmpty)
        expect(m.matches(in: "the ready API returns a decision").map(\.name) == ["ready-api"])
        expect(m.matches(in: "Harbor is down").map(\.name) == ["acme-web"])
    },

    TestCase(suite, "a nickname two repos both claim is ambiguous, so it never fires") {
        let shared = [
            RepoIndexEntry(name: "acme-platform", slug: "o/a", aliases: ["Acme platform", "platform API"], oneLine: "", updatedAt: nil),
            RepoIndexEntry(name: "storefront-platform", slug: "o/s", aliases: ["ServiceA", "platform API"], oneLine: "", updatedAt: nil),
        ]
        let m = PointerMatcher(entries: shared)
        expect(m.matches(in: "the platform API is slow").isEmpty)
        expect(m.matches(in: "ServiceA is slow").map(\.name) == ["storefront-platform"])
    },

    TestCase(suite, "the index file decodes, and its names and aliases become speech vocabulary") {
        let json = #"[{"name":"acme-web","slug":"acme-co/acme-web","aliases":["Harbor","CartRunner"],"oneLine":"The web app.","updatedAt":"2026-11-25T10:00:00Z"}]"#
        let decoded = try JSONDecoder().decode([RepoIndexEntry].self, from: Data(json.utf8))
        expect(decoded.count == 1 && decoded[0].aliases == ["Harbor", "CartRunner"])
        let words = RepoIndexEntry.vocabulary(decoded)
        expect(words.contains("Harbor") && words.contains("CartRunner") && words.contains("acme-web"))
    },
]

// The index shows which commit each repo's notes were built from (26 Nov request).
let repoCommitTests: [TestCase] = [
    TestCase("RepoCommit", "an entry carries the commit its notes describe, and older entries still decode") {
        let json = #"[{"name":"acme-web","slug":"o/acme-web","aliases":[],"oneLine":"x","updatedAt":"2026-11-25T10:58:43Z","branch":"dev","sha":"9acfaef1c2d3e4f5","commitDate":"2026-11-25T09:12:00Z","commitSubject":"Fix the Beacon panel"},{"name":"old","slug":"o/old","aliases":[],"oneLine":"y","updatedAt":null}]"#
        let entries = try JSONDecoder().decode([RepoIndexEntry].self, from: Data(json.utf8))
        expect(entries[0].sha == "9acfaef1c2d3e4f5" && entries[0].branch == "dev" && entries[0].commitSubject == "Fix the Beacon panel")
        expect(entries[1].sha == nil)
    },

    TestCase("RepoCommit", "the commit line reads as branch, short hash, then local date and time") {
        let json = #"{"name":"a","slug":"o/a","aliases":[],"oneLine":"x","updatedAt":null,"branch":"dev","sha":"9acfaef1c2d3e4f5","commitDate":"2026-11-25T09:12:00Z"}"#
        let entry = try JSONDecoder().decode(RepoIndexEntry.self, from: Data(json.utf8))
        let line = entry.commitLine(timeZone: TimeZone(identifier: "Asia/Kolkata")!)
        expect(line == "dev @ 9acfaef · 25 Nov 2026, 2:42 PM", line)
        let bare = try JSONDecoder().decode(RepoIndexEntry.self, from: Data(#"{"name":"a","slug":"o/a","aliases":[],"oneLine":"x","updatedAt":null}"#.utf8))
        expect(bare.commitLine(timeZone: .current) == "Commit not recorded yet")
    },
]
