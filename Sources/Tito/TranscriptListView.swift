import AppKit
import TitoCore
import SwiftUI

/// The live transcript. Click a line to select it, shift-click to select a range, ⌘A to
/// select every line; ⌘C copies the selected lines. Right-click a settled line › Fix… to fix it.
/// Settled lines that mention a repo get a chip; clicking it explains that line.
///
/// It follows new lines only while you're at the bottom. Scrolling up, or selecting a line,
/// stops it following, and "Jump to latest" brings you back. Before (until 3 Dec) it scrolled
/// to the bottom every time the newest line's words changed, several times a second, so in a call
/// you couldn't scroll up to select lines.
struct TranscriptListView: View {
    @ObservedObject var session: SessionController
    @ObservedObject var ask: AskController
    /// Right-click › Delete on settled lines (10 Dec). Nil in meeting size, which has no Undo bar.
    var onDelete: ((Set<Int>) -> Void)? = nil
    @State private var following = true

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if session.transcript.lines.isEmpty {
                        Text(emptyText)
                            .font(Theme.body)
                            .foregroundStyle(.secondary)
                            .padding(.top, 8)
                    }
                    // Room lines that repeat the call are left out (Settings › Meetings can show them).
                    let hidden = ask.hiddenIDs
                    let visible = session.transcript.lines.filter { !hidden.contains($0.id) }
                    let turns = Self.turnIDs(visible)
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, line in
                        LineRow(
                            line: line,
                            showsSpeaker: index == 0 || visible[index - 1].speaker != line.speaker,
                            selected: ask.selection.contains(line.id),
                            isCursor: ask.cursor == line.id,
                            pointers: line.isFinal ? ask.matcher.matches(in: line.text) : [],
                            prs: line.isFinal ? (ask.pipeline?.mentioned(in: line.text) ?? []) : [],
                            onFix: line.isFinal ? { text, everywhere, future in
                                if let change = session.fixLine(line.id, to: text, everywhere: everywhere), future {
                                    session.rememberFix(change)
                                }
                            } : nil,
                            deletions: onDelete == nil || !line.isFinal ? [] : deletions(for: line, turn: turns[line.id] ?? [line.id]),
                            onDelete: { onDelete?($0) }
                        ) { extend in
                            ask.click(line.id, extend: extend)
                        } onPointer: {
                            ask.selectOnly(line.id)
                        }
                        .id(line.id)
                    }
                }
                .padding(12)
            }
            // Moving up (trackpad or mouse wheel) stops following; coming back down to the bottom
            // follows again. Tito only ever scrolls down, and new lines only make the list longer,
            // so neither looks like moving up. A line hidden as a repeat makes it shorter, which can
            // nudge the position up: that isn't counted.
            .onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { old, new in
                let shorter = new.contentSize.height < old.contentSize.height - 0.5
                if new.contentOffset.y < old.contentOffset.y - 1, !shorter {
                    following = false
                } else if new.contentOffset.y > old.contentOffset.y, Self.atBottom(new) {
                    following = true
                }
            }
            .onChange(of: session.transcript.lines.last?.text) {
                if following, let last = session.transcript.lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
            .onChange(of: ask.cursor) {
                if let cursor = ask.cursor {
                    following = false
                    proxy.scrollTo(cursor, anchor: .center)
                }
            }
            .overlay(alignment: .bottom) {
                if !following, let last = session.transcript.lines.last {
                    Button {
                        following = true
                        proxy.scrollTo(last.id, anchor: .bottom)
                    } label: {
                        Label("Jump to latest", systemImage: "arrow.down")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .padding(.bottom, Theme.s3)
                    .help("Go to the newest line and keep following the conversation")
                }
            }
        }
        .onAppear { ask.transcriptsShown += 1 }
        .onDisappear { ask.transcriptsShown -= 1 }
    }

    /// For each line, the settled lines of its turn: consecutive visible lines by one speaker.
    private static func turnIDs(_ visible: [TranscriptLine]) -> [Int: Set<Int>] {
        var out: [Int: Set<Int>] = [:]
        var group: [TranscriptLine] = []
        func close() {
            let ids = Set(group.filter(\.isFinal).map(\.id))
            for line in group { out[line.id] = ids }
            group = []
        }
        for line in visible {
            if let last = group.last, last.speaker != line.speaker { close() }
            group.append(line)
        }
        close()
        return out
    }

    /// The Delete items for a settled line's menu: the selection it's part of, the line, its turn.
    private func deletions(for line: TranscriptLine, turn: Set<Int>) -> [(title: String, ids: Set<Int>)] {
        let settled = Set(session.transcript.lines.filter(\.isFinal).map(\.id))
        let selected = ask.selection.intersection(settled)
        var out: [(title: String, ids: Set<Int>)] = []
        if selected.count > 1, selected.contains(line.id) { out.append(("Delete \(selected.count) selected lines", selected)) }
        out.append(("Delete this line", [line.id]))
        if turn.count > 1 { out.append(("Delete this turn (\(turn.count) lines)", turn)) }
        return out
    }

    /// Within a line's height of the end counts as the bottom.
    private static func atBottom(_ geometry: ScrollGeometry) -> Bool {
        geometry.visibleRect.maxY >= geometry.contentSize.height - 32
    }

    private var emptyText: String {
        session.state == .listening
            ? "Listening. Text appears here as people speak."
            : "Start listening. \"Room\" is this Mac's mic; \"Call\" is audio this Mac plays, like a Zoom or Meet call. Use headphones so the mic doesn't hear the call."
    }
}

private struct LineRow: View {
    let line: TranscriptLine
    let showsSpeaker: Bool
    let selected: Bool
    let isCursor: Bool
    let pointers: [RepoIndexEntry]
    let prs: [PipelinePR]
    /// Fixes this line by hand (right-click › Fix…); nil while the engine may still change it.
    let onFix: ((_ text: String, _ everywhere: Bool, _ future: Bool) -> Void)?
    /// Right-click › Delete items for this line; empty for none.
    var deletions: [(title: String, ids: Set<Int>)] = []
    var onDelete: (Set<Int>) -> Void = { _ in }
    let onClick: (_ extend: Bool) -> Void
    let onPointer: () -> Void
    @State private var fixing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button { onClick(NSEvent.modifierFlags.contains(.shift)) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    if showsSpeaker {
                        Text(line.speaker.label.uppercased())
                            .font(.system(size: 10.5 * Theme.scale, weight: .semibold)).tracking(0.9)
                            .foregroundStyle(Color.primary.opacity(line.speaker == .me ? 0.6 : 0.4))
                            .padding(.top, 8)
                    }
                    Text(line.text)
                        .font(Theme.body)
                        .italic(!line.isFinal)
                        .foregroundStyle(line.isFinal ? Color.primary : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                if onFix != nil { Button("Fix…") { fixing = true } }
                if !deletions.isEmpty {
                    Divider()
                    ForEach(deletions, id: \.title) { item in
                        Button(item.title, role: .destructive) { onDelete(item.ids) }
                    }
                }
            }
            .popover(isPresented: $fixing, arrowEdge: .bottom) {
                FixTextView(title: "Fix this line", original: line.text, matches: nil) { text, everywhere, future in
                    fixing = false
                    onFix?(text, everywhere, future)
                } onCancel: { fixing = false }
            }
            .accessibilityLabel("\(line.speaker.label): \(line.text)")
            .accessibilityHint("Selects this line. Shift-click selects a range. Right-click to fix or delete it.")
            .accessibilityAddTraits(selected ? .isSelected : [])
            if !prs.isEmpty || !pointers.isEmpty {
                HStack(spacing: 6) {
                    ForEach(pointers, id: \.name) { entry in
                        Button(action: onPointer) { Chip(text: entry.name) }
                            .buttonStyle(.plain)
                            .help("\(entry.oneLine) Click to select this line, then press E to explain it.")
                            .accessibilityLabel("Repo \(entry.name). Selects this line.")
                    }
                    ForEach(prs) { pr in
                        Button {
                            if let url = SafeLinks.gitHub(pr.url) { NSWorkspace.shared.open(url) }
                        } label: {
                            // A String, not a localized Text, so 1204 doesn't become "4,009".
                            Chip(text: pr.repo + " #" + String(pr.number) + " · " + (pr.state == .open ? (pr.stage ?? .ready).rawValue : pr.state.rawValue),
                                 symbol: "arrow.up.right")
                        }
                        .buttonStyle(.plain)
                        .help("\(pr.title) (\(pr.age(now: Date()))). Opens on GitHub in your browser.")
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .fill(selected ? Theme.selection : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .stroke(isCursor ? Theme.signal.opacity(0.6) : Color.clear, lineWidth: 1)
        )
    }
}
