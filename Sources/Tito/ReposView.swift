import TitoCore
import SwiftUI

/// Every repo in the index at a glance: which commit its notes describe (branch, hash,
/// date and time) and when they were written. Reads the same files the helper writes.
struct ReposView: View {
    @ObservedObject var ask: AskController
    let open: (String) -> Void

    var body: some View {
        Group {
            if ask.entries.isEmpty {
                Text("Your repos appear here after their first refresh. Turn on answers to start.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).padding(40)
            } else {
                Table(ask.entries) {
                    TableColumn("Repo") { entry in
                        Button(entry.name) { open(entry.name) }.buttonStyle(.link)
                    }
                    .width(min: 150, ideal: 190)
                    TableColumn("Commit the notes describe") { entry in
                        Text(entry.commitLine(timeZone: .current)).font(Theme.mono)
                    }
                    .width(min: 220, ideal: 260)
                    TableColumn("Commit title") { entry in
                        Text(entry.commitSubject ?? "").foregroundStyle(.secondary).help(entry.commitSubject ?? "")
                    }
                    TableColumn("Notes written") { entry in
                        Text(entry.indexedLine(timeZone: .current) ?? "").foregroundStyle(.secondary)
                    }
                    .width(min: 140, ideal: 150)
                }
            }
        }
        .toolbar {
            ToolbarItem {
                Button("Refresh all") { ask.refreshRepo(nil) }
            }
        }
    }
}

/// One repo: what it's called, which commit the notes describe, what it holds, its
/// architecture and its last 20 key decisions.
struct RepoEntryView: View {
    let entry: RepoIndexEntry
    @ObservedObject var ask: AskController
    var onBack: (() -> Void)? = nil
    @State private var document: RepoDocument?
    @State private var refreshRequested = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let onBack {
                    Button(action: onBack) { Label("All repos", systemImage: "chevron.left") }
                        .buttonStyle(.link)
                }
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.name).font(Theme.title)
                        if !entry.aliases.isEmpty {
                            Text("Also called: " + entry.aliases.joined(separator: ", ")).font(Theme.body).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button(refreshRequested ? "Refresh asked for" : "Refresh now") {
                        ask.refreshRepo(entry.name)
                        refreshRequested = true
                    }
                    .disabled(refreshRequested)
                }
                commitBox
                Text(entry.oneLine)
                if let pipeline = ask.pipeline {
                    repoPipeline(pipeline.board(repo: entry.name, includeBots: false), days: pipeline.windowDays)
                }
                ForEach(Array((document?.sections ?? []).enumerated()), id: \.offset) { _, section in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(section.heading)
                            .font(Theme.bodyStrong)
                        ForEach(Array(section.blocks.enumerated()), id: \.offset) { _, block in
                            switch block {
                            case .paragraph(let text): MarkdownText(text, entries: ask.entries)
                            case .bullet(let text): MarkdownText("- " + text, entries: ask.entries)
                            }
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            if let files = try? BridgeFiles.standard(), let text = try? String(contentsOf: files.repoEntry(entry.name), encoding: .utf8) {
                document = RepoDocument(markdown: text)
            }
        }
    }

    /// This repo's work in flight: open PRs by stage, and what merged or was closed recently.
    private func repoPipeline(_ board: PipelineSnapshot.Board, days: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Pipeline: \(board.openCount) open · \(board.merged.count) merged and \(board.closed.count) closed in \(days) days")
                .font(Theme.bodyStrong)
            ForEach(board.approved + board.changes + board.ready + board.draft) { pr in
                HStack(spacing: 6) {
                    Text((pr.stage ?? .ready).rawValue).font(Theme.small)
                        .foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
                    PRRow(pr: pr, showRepo: false, showAuthor: true)
                }
            }
            ForEach(Array(board.merged.prefix(10))) { pr in
                HStack(spacing: 6) {
                    Text("merged").font(Theme.small)
                        .foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
                    PRRow(pr: pr, showRepo: false, showAuthor: true)
                }
            }
            ForEach(board.closed) { pr in
                HStack(spacing: 6) {
                    Text("closed").font(Theme.small)
                        .foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
                    PRRow(pr: pr, showRepo: false, showAuthor: true)
                }
            }
        }
    }

    private var commitBox: some View {
        VStack(alignment: .leading, spacing: 3) {
            LabeledContent("Notes describe") {
                Text(entry.commitLine(timeZone: .current)).font(Theme.mono).textSelection(.enabled)
            }
            if let subject = entry.commitSubject {
                LabeledContent("Commit title") { Text(subject).textSelection(.enabled) }
            }
            if let full = entry.sha {
                LabeledContent("Full hash") { Text(full).font(Theme.mono).textSelection(.enabled) }
            }
            if let written = entry.indexedLine(timeZone: .current) {
                LabeledContent("Notes written") { Text(written) }
            }
        }
        .font(Theme.body)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.cardRadius).fill(Theme.cardFill))
    }
}
