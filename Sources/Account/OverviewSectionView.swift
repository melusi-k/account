import SwiftData
import SwiftUI

/// A short overview at the top of the commitments list: what is due next, how many
/// commitments are paused, and this period's progress as plain counts. No amounts and
/// no percentages (PHASE-2-PLAN.md, P2-7).
struct OverviewSectionView: View {
    /// Changes whenever the stored commitments or pauses change, so the overview reloads.
    let refreshKey: String

    @Environment(\.modelContext) private var modelContext
    @AppStorage("accountingDay") private var accountingDay = 1

    @State private var summary: OverviewSummary?

    var body: some View {
        Section("Overview") {
            VStack(alignment: .leading, spacing: 6) {
                if let summary {
                    overviewLines(summary)
                } else {
                    Text("Loading the overview")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
            .task(id: refreshKey) {
                reload()
            }
        }
    }

    @ViewBuilder
    private func overviewLines(_ summary: OverviewSummary) -> some View {
        Text("\(summary.activeCount) active")
        if summary.pausedCount > 0 {
            Text("\(summary.pausedCount) paused")
                .foregroundStyle(.secondary)
        }
        Text(periodText(summary))
            .foregroundStyle(.secondary)
        if summary.nextDue.isEmpty {
            Text("Nothing scheduled ahead")
                .foregroundStyle(.secondary)
        } else {
            Text("Next due")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ForEach(summary.nextDue) { item in
                Text("\(dateText(item.date)): \(item.commitmentName)")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Next due, \(item.commitmentName), \(dateText(item.date))")
            }
        }
    }

    private func periodText(_ summary: OverviewSummary) -> String {
        if summary.dueThisPeriod == 0 {
            return "\(summary.periodLabel): nothing due"
        }
        if summary.periodIsCompleted {
            return "\(summary.periodLabel): \(summary.dueThisPeriod) due, account completed"
        }
        return "\(summary.periodLabel): \(summary.dueThisPeriod) due, \(summary.answeredThisPeriod) answered"
    }

    private func dateText(_ date: CivilDate) -> String {
        date.dateForPicker().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    private func reload() {
        summary = try? OverviewStore.summary(
            today: CivilDate.today(),
            accountingDay: accountingDay,
            in: modelContext
        )
    }
}
