import Foundation
@testable import TitoCore

private let suite = "GitHubPeople"

/// A made-up team, shaped like a real one: logins of every kind, and display names as GitHub gives them.
private let team: [GitHubPeople.Author] = [
    .init(login: "arjunmehta", name: "Arjun  Mehta"),
    .init(login: "Kiran-acmedev", name: nil),
    .init(login: "rohanacmedev", name: nil),
    .init(login: "SameerSinghKapoor", name: nil),
    .init(login: "VikramJoshiFabrikam", name: nil),
    .init(login: "Ishaan-Fabrikam", name: nil),
    .init(login: "tejzinc", name: "Tejzinc"),
    .init(login: "meera-acmedev", name: nil),
    .init(login: "NikhilRao01", name: "Nikhil"),
    .init(login: "kavyarao5", name: nil),
]

let gitHubPeopleTests: [TestCase] = [
    TestCase(suite, "the team's logins become the names people say, in order") {
        let names = GitHubPeople.names(for: team)
        expect(names == ["Arjun", "Arjun Mehta", "Kiran", "Rohan", "Sameer", "Vikram", "Ishaan", "Meera", "Nikhil"], "\(names)")
    },

    TestCase(suite, "a suffix shared by two logins is a team tag, not a name") {
        expect(GitHubPeople.sharedSuffixes(team.map(\.login)) == ["acmedev", "fabrikam"])
    },

    TestCase(suite, "a login that can't be split gives no name rather than a made-up word") {
        expect(GitHubPeople.names(for: [.init(login: "kavyarao5", name: nil)]).isEmpty)
        expect(GitHubPeople.names(for: [.init(login: "tejzinc", name: "Tejzinc")]).isEmpty)
    },

    TestCase(suite, "from the pipeline: bots are left out, and the most active author comes first") {
        func pr(_ author: String, _ name: String?, bot: Bool = false) -> PipelinePR {
            PipelinePR(repo: "r", number: 1, title: "t", state: .open, stage: .ready, author: author, authorName: name,
                       bot: bot, base: "dev", head: nil, createdAt: nil, updatedAt: nil, mergedAt: nil, closedAt: nil, url: "")
        }
        let prs = [pr("NikhilRao01", "Nikhil"), pr("arjunmehta", "Arjun Mehta"), pr("arjunmehta", nil),
                   pr("app/dependabot", nil, bot: true)]
        expect(GitHubPeople.names(from: prs) == ["Arjun", "Arjun Mehta", "Nikhil"], "\(GitHubPeople.names(from: prs))")
    },
]
