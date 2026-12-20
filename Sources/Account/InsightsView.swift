import SwiftData
import SwiftUI

/// Read-only insights over completed accounts: how many commitments were kept, partly kept
/// and not kept, per period and per commitment. Counts only (PRD-001 section 5).
struct InsightsView: View {
    private enum PeriodRange: Int, CaseIterable, Identifiable {
        case three = 3
        case six = 6
        case twelve = 12

        var id: Int { rawValue }
        var label: String { "Last \(rawValue)" }
    }

    @Environment(\.modelContext) private var modelContext

    @State private var allPeriods: [TrendPeriod] = []
    @State private var range: PeriodRange = .six
    @State private var loadError: String?

    private var summary: TrendsSummary {
        TrendsEngine.summary(of: allPeriods, limit: range.rawValue)
    }

    var body: some View {
        List {
            if allPeriods.isEmpty && loadError == nil {
                ContentUnavailableView(
                    "No insights yet",
                    systemImage: "chart.bar",
                    description: Text("Complete a monthly account and its answers are counted here.")
                )
            } else {
                rangeSection
                Section {
                    NavigationLink("Historical summary") {
                        HistoricalSummaryView()
                    }
                    .accessibilityIdentifier("insights-historical-summary")
                }
                if allPeriods.count >= 2 {
                    Section {
                        NavigationLink("Compare two periods") {
                            ComparisonView()
                        }
                    }
                }
                periodsSection
                commitmentsSection
            }
            if let loadError {
                Section {
                    Text("Insights could not be loaded. \(loadError)")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Insights")
        .onAppear(perform: reload)
    }

    private var rangeSection: some View {
        Section {
            Picker("Periods shown", selection: $range) {
                ForEach(PeriodRange.allCases) { option in
                    Text(option.label).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("insights-range")
        }
    }

    private var periodsSection: some View {
        Section("By period") {
            ForEach(summary.periods) { period in
                VStack(alignment: .leading, spacing: 4) {
                    Text(periodLabel(period))
                        .font(.headline)
                    Text(countsText(period.counts))
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var commitmentsSection: some View {
        Section("By commitment") {
            ForEach(summary.commitments) { commitment in
                VStack(alignment: .leading, spacing: 4) {
                    Text(commitment.commitmentName)
                        .font(.headline)
                    Text(countsText(commitment.counts))
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func periodLabel(_ period: PeriodTrend) -> String {
        guard let start = try? CivilDate(iso8601: period.periodStartDateISO),
              let end = try? CivilDate(iso8601: period.periodEndDateISO),
              let accountingPeriod = try? AccountingPeriod(startDate: start, endDate: end) else {
            return period.periodStartDateISO
        }
        return MonthlyAccountEngine.periodLabel(accountingPeriod)
    }

    private func countsText(_ counts: AnswerCounts) -> String {
        "\(counts.kept) kept, \(counts.partlyKept) partly kept, \(counts.notKept) not kept"
    }

    private func reload() {
        do {
            allPeriods = try TrendsStore.completedPeriods(in: modelContext)
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}
