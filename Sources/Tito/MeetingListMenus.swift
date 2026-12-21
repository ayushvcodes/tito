import SwiftUI
import TitoCore

/// Sort and filter for the meetings list, beside its "Meetings" heading (5 Dec). The filter
/// button fills in while anything is filtered out, so a short list is never a surprise.
struct MeetingListMenus: View {
    @ObservedObject var library: MeetingLibrary

    var body: some View {
        HStack(spacing: Theme.s2) {
            Menu {
                Picker("Sort", selection: $library.sort) {
                    ForEach(MeetingSort.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .help("Sort meetings: \(library.sort.label)")

            Menu {
                Picker("When", selection: $library.filter.period) {
                    ForEach(MeetingPeriod.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                Divider()
                Toggle("With saved audio", isOn: $library.filter.withAudio)
                Toggle("With questions", isOn: $library.filter.withQuestions)
                if library.filter.isActive {
                    Divider()
                    Button("Show all meetings") { library.filter = MeetingFilter() }
                }
            } label: {
                Image(systemName: library.filter.isActive
                      ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            .help(library.filter.isActive ? "Some meetings are hidden by the filter" : "Filter meetings")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}
