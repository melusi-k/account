import SwiftData
import SwiftUI

/// Read-only comparison of two completed periods. Plain differences and counts only
/// (PRD-001 section 5).
struct ComparisonView: View {
    @Environment(\.modelContext) private var modelContext

    @State private var periods: [TrendPeriod] = []
    @State private var firstStart: String?
    @State private var secondStart: String?
    @State private var loadError: String?

    var body: some View {
        List {
            if periods.count < 2 && loadError == nil {
                ContentUnavailableView(
                    "Nothing to compare yet",
                    systemImage: "arrow.left.arrow.right",
                    description: Text("Complete at least two monthly accounts to compare them.")
                )
            } else {
                pickersSection
                if let comparison {
                    summarySection(comparison)
                    commitmentsSection(comparison)
                }
            }
            if let loadError {
                Section {
                    Text("The periods could not be loaded. \(loadError)")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Compare periods")
        .onAppear(perform: reload)
    }

    private var comparison: PeriodComparison? {
        guard let firstStart, let secondStart, firstStart != secondStart,
              let first = periods.first(where: { $0.periodStartDateISO == firstStart }),
              let second = periods.first(where: { $0.periodStartDateISO == secondStart }) else {
            return nil
        }
        return PeriodComparisonEngine.compare(first, second)
    }

    private var pickersSection: some View {
        Section {
            Picker("First period", selection: Binding(
                get: { firstStart ?? "" },
                set: { firstStart = $0 }
            )) {
                ForEach(periods, id: \.periodStartDateISO) { period in
                    Text(label(for: period)).tag(period.periodStartDateISO)
                }
            }
            .accessibilityIdentifier("compare-first-period")
            Picker("Second period", selection: Binding(
                get: { secondStart ?? "" },
                set: { secondStart = $0 }
            )) {
                ForEach(periods, id: \.periodStartDateISO) { period in
                    Text(label(for: period)).tag(period.periodStartDateISO)
                }
            }
            .accessibilityIdentifier("compare-second-period")
            if firstStart == secondStart {
                Text("Choose two different periods.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func summarySection(_ comparison: PeriodComparison) -> some View {
        Section("Summary") {
            Text("\(comparison.sameCount) answered the same")
            Text("\(comparison.changedCount) answered differently")
            Text("\(comparison.onlyInLaterCount) only in the later period")
            Text("\(comparison.onlyInEarlierCount) only in the earlier period")
        }
    }

    private func commitmentsSection(_ comparison: PeriodComparison) -> some View {
        Section("By commitment") {
            ForEach(comparison.commitments) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.commitmentName)
                        .font(.headline)
                    Text(description(of: item.change))
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func description(of change: CommitmentChange) -> String {
        switch change {
        case .same(let answer):
            return "\(answerText(answer)) in both periods"
        case .changed(let from, let to):
            return "\(answerText(from)), then \(answerText(to).lowercased())"
        case .onlyInLater(let answer):
            return "Only in the later period: \(answerText(answer).lowercased())"
        case .onlyInEarlier(let answer):
            return "Only in the earlier period: \(answerText(answer).lowercased())"
        }
    }

    private func answerText(_ answer: AccountAnswer) -> String {
        switch answer {
        case .kept: return "Kept"
        case .partlyKept: return "Partly kept"
        case .notKept: return "Not kept"
        }
    }

    private func label(for period: TrendPeriod) -> String {
        guard let start = try? CivilDate(iso8601: period.periodStartDateISO),
              let end = try? CivilDate(iso8601: period.periodEndDateISO),
              let accountingPeriod = try? AccountingPeriod(startDate: start, endDate: end) else {
            return period.periodStartDateISO
        }
        return MonthlyAccountEngine.periodLabel(accountingPeriod)
    }

    private func reload() {
        do {
            periods = try TrendsStore.completedPeriods(in: modelContext)
                .sorted { $0.periodStartDateISO > $1.periodStartDateISO }
            loadError = nil
            if periods.count >= 2 {
                if firstStart == nil { firstStart = periods[1].periodStartDateISO }
                if secondStart == nil { secondStart = periods[0].periodStartDateISO }
            }
        } catch {
            loadError = error.localizedDescription
        }
    }
}
