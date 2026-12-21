import TitoCore
import SwiftUI

/// Settings › Usage: what Tito's use of its answering agent has added up to, in plain words.
/// The helper writes the totals (Bridge/usage.json); this only shows them, re-reading every
/// 10 seconds while the tab is open.
struct UsageSettings: View {
    let files: BridgeFiles?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { _ in
            content(files?.usage())
        }
    }

    @ViewBuilder private func content(_ usage: UsageSummary?) -> some View {
        Form {
            Section {
                Text("Tito answers your questions with the agent you chose, and uses it to keep its picture of your repos up to date. This is what that has used.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let usage, usage.since != nil, !usage.periods.isEmpty {
                Section { table(usage.periods) }
                Section("What “worth” means") {
                    Text("What these calls cost at the provider’s pay-as-you-go prices, where the agent reports it. With Claude Code on a Claude Pro or Max plan you aren’t charged this: it counts toward your plan’s usage limits. With an API key, this is what’s billed. Some agents report no cost; their calls count as not priced.")
                        .font(Theme.small).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Section { footnotes(usage) }
            } else {
                Section {
                    Text("Nothing counted yet. Tito starts counting from the next answer or repo refresh.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func table(_ periods: [UsageSummary.Period]) -> some View {
        let worth = UsageText.dollars(periods.map { UsageText.decimal($0.cost) ?? 0 })
        let anyFailed = periods.contains { $0.failed > 0 }
        return Grid(alignment: .trailing, horizontalSpacing: Theme.s4, verticalSpacing: Theme.s2) {
            GridRow {
                Text("").gridColumnAlignment(.leading)
                ForEach(periods, id: \.label) { Text($0.label).font(Theme.smallStrong).foregroundStyle(.secondary) }
            }
            Divider()
            row("Answers", periods.map { "\($0.answers)" })
            row("Repo refreshes", periods.map { "\($0.refreshes)" })
            if anyFailed { row("Didn’t finish", periods.map { "\($0.failed)" }) }
            Divider()
            GridRow {
                Text("Worth").font(Theme.bodyStrong)
                ForEach(Array(worth.enumerated()), id: \.offset) { Text($0.element).font(Theme.bodyStrong) }
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .contain)
    }

    private func row(_ label: String, _ values: [String]) -> some View {
        GridRow {
            Text(label)
            ForEach(Array(values.enumerated()), id: \.offset) { Text($0.element) }
        }
    }

    @ViewBuilder private func footnotes(_ usage: UsageSummary) -> some View {
        if let all = usage.periods.last {
            let split = UsageText.dollars([UsageText.decimal(all.answersCost) ?? 0, UsageText.decimal(all.refreshesCost) ?? 0])
            Text("Over all time, answers were worth \(split[0]) and keeping the repos up to date \(split[1]).")
        }
        if let all = usage.periods.last, let estimated = UsageText.decimal(all.estimatedCost), estimated > 0 {
            Text("Includes \(UsageText.dollars([estimated])[0]) estimated for calls Tito stopped before Claude reported a cost. Claude only reports a request’s full output when it finishes, so these estimates can only be too low.")
                .font(Theme.small).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let all = usage.periods.last, let unpriced = all.unpriced, unpriced > 0 {
            Text("\(unpriced) \(unpriced == 1 ? "call" : "calls") couldn’t be priced (stopped before starting, or a model Tito has no prices for) and \(unpriced == 1 ? "isn’t" : "aren’t") in the totals.")
                .font(Theme.small).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let since = usage.since.flatMap(Self.date) {
            Text("Counting since \(since.formatted(date: .abbreviated, time: .shortened)). Earlier use wasn’t recorded.")
                .font(Theme.small).foregroundStyle(.secondary)
        }
    }

    private static func date(_ iso: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: iso)
    }
}
