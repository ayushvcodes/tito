import AppKit
import TitoCore
import SwiftUI

/// Work in flight across the repos: what needs attention first, then open PRs by stage, and
/// PRs merged or closed without merging in the rolling window. From GitHub via the helper.
struct PipelineView: View {
    @ObservedObject var ask: AskController
    @ObservedObject var settings: AppSettings
    @State private var repo: String?
    @State private var query = ""
    /// The check time when "Refresh now" was pressed; the button waits until it changes.
    @State private var refreshAskedAt: String??

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.s3) {
                Picker("Repo", selection: $repo) {
                    Text("All repos").tag(String?.none)
                    ForEach(ask.entries) { Text($0.name).tag(Optional($0.name)) }
                }
                .frame(maxWidth: 260)
                TextField("Search title, author or #number", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 280)
                Toggle("Bot PRs", isOn: $settings.showBotPRs)
                Spacer()
                Text(freshness).font(Theme.small).foregroundStyle(.secondary)
                let waiting = refreshAskedAt != nil && refreshAskedAt! == ask.pipeline?.generatedAt
                Button(waiting ? "Reading GitHub…" : "Refresh now") {
                    refreshAskedAt = .some(ask.pipeline?.generatedAt)
                    ask.refreshPipeline()
                }
                .disabled(waiting)
                .help("Read open, merged and closed pull requests from GitHub now")
            }
            .padding(.horizontal, Theme.s4)
            .padding(.vertical, Theme.s2)
            Divider()
            if let pipeline = ask.pipeline {
                let board = pipeline.board(repo: repo, includeBots: settings.showBotPRs).filtered(query)
                attention(board)
                Divider()
                PipelineBoard(board: board, days: pipeline.windowDays, showRepo: repo == nil, showAuthors: settings.showAuthors)
            } else {
                Text("Pull requests appear here after Tito first reads GitHub, at \(RefreshTimes.text(settings.refreshTimes)) while Tito is open, or now with Refresh now.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).padding(40)
                Spacer()
            }
        }
    }

    /// The one line to read first: what can merge, what's blocked, what's waiting.
    private func attention(_ board: PipelineSnapshot.Board) -> some View {
        HStack(spacing: Theme.s5) {
            count(board.approved.count, "approved, ready to merge", .green)
            count(board.changes.count, "with changes requested", .orange)
            count(board.ready.count, "waiting for review", .blue)
            count(board.draft.count, "drafts", .secondary)
            Spacer()
        }
        .padding(.horizontal, Theme.s4)
        .padding(.vertical, Theme.s3)
    }

    private func count(_ n: Int, _ label: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
            Text("\(n)").font(Theme.figure)
            Text(label).font(Theme.body).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var freshness: String {
        guard let at = ask.pipeline?.generatedAt.flatMap({ ISO8601DateFormatter().date(from: $0) }) else { return "" }
        return "Checked \(at.formatted(date: .omitted, time: .shortened))"
    }
}

/// Three columns: open (grouped by stage), merged, closed without merging.
struct PipelineBoard: View {
    let board: PipelineSnapshot.Board
    let days: Int
    let showRepo: Bool
    let showAuthors: Bool
    @State private var showAllMerged = false
    private let mergedLimit = 50

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            column("Open", board.openCount) {
                group("Approved", board.approved, .green)
                group("Changes requested", board.changes, .orange)
                group("Ready for review", board.ready, .blue)
                group("Draft", board.draft, .secondary)
            }
            Divider()
            column("Merged in \(days) days", board.merged.count) {
                ForEach(showAllMerged ? board.merged : Array(board.merged.prefix(mergedLimit))) {
                    PRRow(pr: $0, showRepo: showRepo, showAuthor: showAuthors)
                }
                if board.merged.count > mergedLimit {
                    Button(showAllMerged ? "Show the newest \(mergedLimit)" : "Show all \(board.merged.count)") { showAllMerged.toggle() }
                        .padding(.top, Theme.s1)
                }
            }
            Divider()
            column("Closed without merging", board.closed.count) {
                ForEach(board.closed) { PRRow(pr: $0, showRepo: showRepo, showAuthor: showAuthors) }
            }
        }
    }

    private func column<Content: View>(_ title: String, _ n: Int, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(Theme.bodyStrong)
                Text("\(n)").font(Theme.body).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(Theme.s3)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) { content() }
                    .padding(.horizontal, Theme.s3).padding(.bottom, Theme.s3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.025))
    }

    @ViewBuilder private func group(_ title: String, _ prs: [PipelinePR], _ color: Color) -> some View {
        if !prs.isEmpty {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(title).font(Theme.smallStrong)
                Text("\(prs.count)").font(Theme.small).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.top, Theme.s2)
            ForEach(prs) { PRRow(pr: $0, showRepo: showRepo, showAuthor: showAuthors) }
        }
    }
}

/// One PR: title, then repo and number, who, and how recent. Click opens it on GitHub.
struct PRRow: View {
    let pr: PipelinePR
    let showRepo: Bool
    let showAuthor: Bool

    var body: some View {
        Button {
            if let url = SafeLinks.gitHub(pr.url) { NSWorkspace.shared.open(url) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(pr.title).font(Theme.body).lineLimit(2).multilineTextAlignment(.leading)
                Text(details).font(Theme.small).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
            .padding(Theme.s2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.cardRadius).fill(.background))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).stroke(Theme.cardStroke))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverLift(1.02)
        .help("\(pr.title)\n\(details)\nOpens #\(String(pr.number)) on GitHub in your browser.")
    }

    private var details: String {
        // Number and age first, so a narrow column cuts the least useful part.
        var parts = ["#" + String(pr.number), pr.age(now: Date())]
        if showRepo { parts.append(pr.repo) }
        if showAuthor, !pr.author.isEmpty { parts.append(pr.author) }
        if pr.base != "dev" { parts.append("into \(pr.base)") }
        if pr.bot == true { parts.append("bot") }
        return parts.joined(separator: " · ")
    }
}
