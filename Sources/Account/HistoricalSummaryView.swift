import SwiftData
import SwiftUI

/// #89 (slice 1): the historical summary screen. Read-only, and deliberately plain.
///
/// Every line on this screen comes from `HistoricalSummaryPresentation`, which states each metric
/// against its denominator, keeps currencies apart, discloses the entries a total could not include,
/// and says what the completed record cannot answer. This file only draws it: no arithmetic, no
/// formatting and no wording of its own, so there is nothing here that could quietly disagree with
/// the contract in docs/FIN-89-HISTORICAL-SUMMARY-CONTRACT.md.
struct HistoricalSummaryView: View {
    @Environment(\.modelContext) private var modelContext

    @State private var presentation: HistoricalSummaryPresentation?
    @State private var loadError: String?

    var body: some View {
        List {
            if let presentation, presentation.periods.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No history yet",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("Complete a monthly account and its figures are kept here, unchanged.")
                    )
                    .accessibilityIdentifier("HistoricalSummaryEmptyState")
                }
            } else if let presentation {
                Section {
                    Text(presentation.periodsRecordedLine)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("HistoricalSummaryPeriodsRecorded")
                }
                ForEach(presentation.periods) { period in
                    periodSection(period)
                }
                notStatedSection
            } else if loadError == nil {
                Section {
                    ProgressView()
                }
            }
            if let loadError {
                Section {
                    Text("The history could not be loaded. \(loadError)")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Historical summary")
        .accessibilityIdentifier("HistoricalSummary")
        .onAppear(perform: reload)
    }

    private func periodSection(_ period: HistoricalPeriodPresentation) -> some View {
        Section {
            Text(period.entryCountLine)
                .foregroundStyle(.secondary)
            Text(period.answersLine)
            ForEach(period.committedLines, id: \.self) { line in
                Text(line)
            }
            if let withoutAmountLine = period.withoutAmountLine {
                Text(withoutAmountLine)
                    .foregroundStyle(.secondary)
            }
            ForEach(period.totalsLines, id: \.self) { line in
                Text(line)
            }
        } header: {
            Text(period.title)
        } footer: {
            Text(period.comparisonLine)
        }
    }

    private var notStatedSection: some View {
        Section("Not stated for past periods") {
            ForEach(HistoricalSummaryPresentation.notStatedLines, id: \.self) { line in
                Text(line)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func reload() {
        do {
            let summary = try HistoricalSummaryEngine.summary(in: modelContext)
            presentation = HistoricalSummaryPresentation.make(from: summary)
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}
