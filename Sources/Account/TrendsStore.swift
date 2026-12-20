import Foundation
import SwiftData

/// Reads completed snapshots into plain `TrendPeriod` values for `TrendsEngine`. Read-only:
/// nothing here inserts, edits or deletes a stored record.
@MainActor
enum TrendsStore {
    /// The latest completed version of each period lineage, keyed by lineage.
    ///
    /// This is the one place that decides which version of a period is the record. `#89`'s money
    /// summaries read the same selection rather than making a second one, so the two can never
    /// disagree about which version of a period they are describing.
    static func latestCompletedVersions(in context: ModelContext) throws -> [CompletedAccountSnapshotRecord] {
        let snapshots = try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>())
        let byLineage = Dictionary(grouping: snapshots, by: \.periodLineageKey)
        return byLineage.values.compactMap { lineageSnapshots in
            lineageSnapshots.max(by: { $0.versionNumber < $1.versionNumber })
        }
    }

    /// One `TrendPeriod` per period lineage, taken from its latest completed version.
    /// An entry whose stored answer is not a known answer is skipped, never guessed.
    static func completedPeriods(in context: ModelContext) throws -> [TrendPeriod] {
        var periods: [TrendPeriod] = []
        for latest in try latestCompletedVersions(in: context) {
            let snapshotID = latest.id
            let records = try context.fetch(FetchDescriptor<CompletedAccountEntrySnapshotRecord>(
                predicate: #Predicate { $0.snapshotID == snapshotID }
            ))
            let entries = records.compactMap { record -> TrendEntry? in
                guard let answer = AccountAnswer(rawValue: record.answerRawValue) else { return nil }
                return TrendEntry(
                    commitmentID: record.originalCommitmentID,
                    commitmentName: record.commitmentName,
                    categoryID: record.categoryID,
                    categoryLabel: record.categoryLabel,
                    answer: answer
                )
            }
            periods.append(TrendPeriod(
                periodStartDateISO: latest.periodStartDateISO,
                periodEndDateISO: latest.periodEndDateISO,
                versionNumber: latest.versionNumber,
                entries: entries
            ))
        }
        return periods
    }
}
