import SwiftData
import SwiftUI

/// Plain wording for the frozen conversion state of a completed account (AC-028).
enum ConversionDisplay {
    static func totalLine(_ summary: CompletionConversionSummary) -> String {
        guard let total = summary.total else { return "Unavailable" }
        let value = "\(total) \(summary.targetCurrency)"
        return summary.status == "partial" ? "\(value) (partial)" : value
    }

    static func statusLine(_ summary: CompletionConversionSummary) -> String {
        switch summary.status {
        case "complete":
            return "Complete: all \(summary.includedCount) amounts were converted."
        case "partial":
            return "Partial: \(summary.includedCount) amounts converted, \(summary.excludedCount) could not be. The excluded amounts are listed in the conversion details."
        case "unavailable":
            return "Unavailable: none of the \(summary.excludedCount) amounts could be converted. Original amounts are unchanged."
        default:
            return "No amounts to convert."
        }
    }
}

/// Inspectable conversion record of one completed account: every original and converted
/// amount, every rate leg, the provider, effective and retrieval times, fresh or cached, and
/// each exclusion with its reason (AC-031). Rendered only from the frozen snapshot.
struct ConversionDetailsView: View {
    let snapshotID: UUID

    @Environment(\.modelContext) private var modelContext
    @Query private var matches: [CompletedAccountSnapshotRecord]
    @State private var entries: [CompletedAccountEntrySnapshotRecord] = []

    init(snapshotID: UUID) {
        self.snapshotID = snapshotID
        _matches = Query(filter: #Predicate<CompletedAccountSnapshotRecord> { $0.id == snapshotID })
    }

    var body: some View {
        List {
            if let summary = CompletionConversion.decodeSummary(matches.first?.totalSummaryCanonicalJSON) {
                Section("Total") {
                    LabeledContent("Converted total", value: ConversionDisplay.totalLine(summary))
                    Text(ConversionDisplay.statusLine(summary))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    LabeledContent("Target currency", value: summary.targetCurrency)
                    LabeledContent("Included", value: "\(summary.includedCount)")
                    LabeledContent("Excluded", value: "\(summary.excludedCount)")
                }
                if !summary.exclusions.isEmpty {
                    Section("Excluded amounts") {
                        ForEach(Array(summary.exclusions.enumerated()), id: \.offset) { _, exclusion in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(exclusion.commitmentName): \(exclusion.amount) \(exclusion.currencyCode)")
                                Text(exclusion.reason)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Section("Lines") {
                ForEach(entries.filter { $0.conversionEvidenceJSON != nil }, id: \.id) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.commitmentName)
                        Text("\(entry.amountCanonical ?? "") \(entry.currencyCode ?? "")")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let converted = entry.convertedAmountCanonical, let target = entry.targetCurrencyCode {
                            Text("Converted: \(converted) \(target)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        if let evidence = CompletionConversion.decodeEvidence(entry.conversionEvidenceJSON) {
                            if let reason = evidence.exclusionReason {
                                Text(reason)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            } else if evidence.legs.isEmpty {
                                Text("Already in the target currency.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(Array(evidence.legs.enumerated()), id: \.offset) { _, leg in
                                Text("1 \(leg.base) = \(leg.rate) \(leg.quote)\(leg.inverted ? " (used inverted)" : ""). \(leg.provider). Rate date \(leg.effectiveAt.formatted(date: .abbreviated, time: .shortened)), retrieved \(leg.retrievedAt.formatted(date: .abbreviated, time: .shortened)), \(leg.origin).")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Conversion details")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            entries = (try? AccountHistoryStore.snapshotEntries(snapshotID: snapshotID, in: modelContext)) ?? []
        }
    }
}
