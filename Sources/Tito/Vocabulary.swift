/// Words every engineering meeting uses, given to the speech engine and to the spoken-name
/// correction. Everything specific to a team comes from elsewhere: repo names and aliases from
/// the repo index, people and products from Settings › Meetings › Names, people from GitHub.
/// (Until 1 Dec this list held one team's product names; it ships in the public app, so it
/// holds nothing team-specific.)
enum Vocabulary {
    static let phase0: [String] = [
        "GitHub", "MCP", "PR", "pull request", "dev branch", "origin/dev", "main branch",
    ]
}
