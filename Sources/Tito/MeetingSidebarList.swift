import SwiftUI
import TitoCore

/// The sidebar's "Now" row and saved meetings, 25 a page, with "‹ 1 2 3 ›" pinned under the
/// list once there's more than one page (7 Dec). Moved out of MainView, which was nearing 400 lines.
struct MeetingSidebarList: View {
    /// Not watched here: it publishes every transcript word. Only the Now row watches it.
    let session: SessionController
    @ObservedObject var library: MeetingLibrary
    @Binding var page: MainView.Page?

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                List(selection: $page) {
                    Section("Now") {
                        NowRow(session: session).tag(MainView.Page.live)
                    }
                    Section {
                        if library.meetings.isEmpty {
                            Text(library.query.isEmpty && !library.filter.isActive ? "No meetings yet" : "Nothing matches")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(library.shown) { meeting in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(meeting.title).font(Theme.bodyStrong).lineLimit(1)
                                Text(MainView.when(meeting, audioBytes: library.audioSizes[meeting.id] ?? 0))
                                    .font(Theme.small).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .tag(MainView.Page.meeting(meeting.id))
                            .id(meeting.id)
                        }
                    } header: {
                        // The sort and filter menus are taller than the label; the gap below keeps them off
                        // the first meeting (5 Dec: they touched it).
                        HStack(alignment: .center) {
                            Text("Meetings")
                            Spacer()
                            MeetingListMenus(library: library)
                        }
                        .padding(.bottom, Theme.s2)
                    }
                }
                // A new page starts at its first meeting, not wherever the last page was scrolled to.
                .onChange(of: library.page) {
                    if let first = library.shown.first?.id { proxy.scrollTo(first, anchor: .top) }
                }
            }
            if library.pageCount > 1 {
                Divider()
                MeetingPager(library: library)
                    .padding(.vertical, Theme.s2)
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// "‹ 1 … 4 5 6 … 25 ›": arrows step a page, a number jumps to it. The tooltip says which
/// meetings are showing ("26–50 of 60").
private struct MeetingPager: View {
    @ObservedObject var library: MeetingLibrary

    var body: some View {
        let count = library.pageCount, current = library.page
        HStack(spacing: Theme.s1) {
            step("chevron.left", to: current - 1, enabled: current > 0, help: "Previous page")
            ForEach(MeetingPaging.items(current: current, count: count), id: \.self) { item in
                switch item {
                case .page(let n):
                    Button { library.page = n } label: {
                        Text("\(n + 1)")
                            .font(n == current ? Theme.smallStrong : Theme.small)
                            .monospacedDigit()
                            .foregroundStyle(n == current ? Theme.signal : Color.primary)
                            .frame(minWidth: 22, minHeight: 22)
                            .background(n == current ? Theme.chipFill : .clear,
                                        in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Page \(n + 1)")
                    .accessibilityAddTraits(n == current ? .isSelected : [])
                case .gap:
                    Text("…").font(Theme.small).foregroundStyle(.secondary)
                }
            }
            step("chevron.right", to: current + 1, enabled: current < count - 1, help: "Next page")
        }
        .frame(maxWidth: .infinity)
        .help("Meetings \(MeetingPaging.rangeText(page: current, total: library.meetings.count))")
    }

    private func step(_ symbol: String, to target: Int, enabled: Bool, help: String) -> some View {
        Button { library.page = target } label: {
            Image(systemName: symbol)
                .font(Theme.smallStrong)
                .frame(minWidth: 22, minHeight: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.4))
        .disabled(!enabled)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// "Listening · 12:07" while listening, "Not listening" otherwise. The clock ticks inside the
/// label, not around the row, so the row and its selection tag stay put.
private struct NowRow: View {
    @ObservedObject var session: SessionController

    var body: some View {
        Label {
            if session.state == .listening {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text("Listening · \(TimeText.clock(session.elapsed()))").monospacedDigit()
                }
            } else {
                Text(session.isRunning ? "Starting…" : "Not listening").foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "record.circle").foregroundStyle(session.state == .listening ? Color.red : Color.secondary)
        }
    }
}

