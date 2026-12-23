import Foundation
import SwiftData

// Debug builds only. A release binary must not be able to write invented completed periods into a
// store, whatever it is launched with: the record is the record, and a fixture writer that ships is a
// data-integrity hole opened for a screenshot. `#if DEBUG` is the fence, not the launch argument.
#if DEBUG

/// A completed-history fixture, for photographing the historical summary screen.
///
/// #89's screen states what a completed record says, so a capture of it needs completed records. The
/// app has no way to reach them from a fresh install without walking three monthly accounts through
/// the review, which is a long and brittle path for a screenshot and would photograph the walkthrough
/// as much as the screen.
///
/// This seeds the isolated store a UI-test launch already names with `-uiTestStoreName`, and only when
/// the launch also asks for it with `-uiTestSeedCompletedHistory`. A normal launch never reaches it:
/// without the argument `seedIfRequested` returns before touching the context, and it refuses to write
/// into a store that already holds completed periods.
///
/// The three periods are shaped to exercise the rules the screen exists for: two periods in one
/// currency so a comparison can be stated, a third that adds a second currency so the comparison is
/// refused, and one entry with no amount so the total's exclusion is on screen rather than in a test.
@MainActor
enum HistoricalSummaryCaptureSeed {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-uiTestSeedCompletedHistory")
    }

    static func seedIfRequested(into context: ModelContext) {
        guard isRequested else { return }
        do {
            let existing = try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>())
            guard existing.isEmpty else { return }
            try seed(into: context)
        } catch {
            // A capture that cannot seed must not silently photograph an empty screen: the UI test
            // asserts the seeded periods are on it, so this failure shows up as a red run.
            print("HISTORICAL SUMMARY SEED FAILED: \(error)")
        }
    }

    private static func seed(into context: ModelContext) throws {
        try period(
            context,
            start: "2026-10-01",
            end: "2026-10-31",
            completedAt: Date(timeIntervalSince1970: 1_793_000_000),
            entries: [
                ("Rent", "Housing", "9500", "ZAR", .kept),
                ("Groceries", "Food", "1200", "ZAR", .kept),
                ("Gym", "Health", "450", "ZAR", .partlyKept),
                ("Internet", "Utilities", "500", "ZAR", .notKept)
            ]
        )
        try period(
            context,
            start: "2026-11-01",
            end: "2026-11-30",
            completedAt: Date(timeIntervalSince1970: 1_795_600_000),
            entries: [
                ("Rent", "Housing", "9500", "ZAR", .kept),
                ("Groceries", "Food", "1300", "ZAR", .kept),
                ("Transport", "Transport", "600", "ZAR", .kept),
                ("Insurance", "Insurance", nil, nil, .kept)
            ]
        )
        let december = try period(
            context,
            start: "2026-12-01",
            end: "2026-12-31",
            completedAt: Date(timeIntervalSince1970: 1_798_300_000),
            entries: [
                ("Rent", "Housing", "9500", "ZAR", .kept),
                ("Groceries", "Food", "1250", "ZAR", .kept),
                ("Gym", "Health", "450", "ZAR", .notKept),
                ("Streaming", "Subscriptions", "20", "USD", .kept)
            ]
        )
        december.frozenTotalsCanonicalJSON = try frozenTotals(
            start: "2026-12-01",
            end: "2026-12-31",
            rows: [
                (.income, "ZAR", "9500", 1),
                (.income, "USD", "20", 1),
                (.expense, "ZAR", "11200", 3),
                (.allocation, "ZAR", "12000", 3)
            ]
        )
        try context.save()
    }

    @discardableResult
    private static func period(
        _ context: ModelContext,
        start: String,
        end: String,
        completedAt: Date,
        entries: [(name: String, category: String, amount: String?, currency: String?, answer: AccountAnswer)]
    ) throws -> CompletedAccountSnapshotRecord {
        let snapshot = CompletedAccountSnapshotRecord(
            periodStartDateISO: start,
            periodEndDateISO: end,
            versionNumber: 1,
            completedAt: completedAt,
            sourceWorkingAccountID: UUID()
        )
        context.insert(snapshot)
        for entry in entries {
            context.insert(CompletedAccountEntrySnapshotRecord(
                snapshotID: snapshot.id,
                originalCommitmentID: UUID(),
                commitmentName: entry.name,
                commitmentKindRawValue: CommitmentKind.recurring.rawValue,
                categoryID: UUID(),
                categoryLabel: entry.category,
                eligibleOccurrenceDatesJSON: "[]",
                amountCanonical: entry.amount,
                currencyCode: entry.currency,
                answerRawValue: entry.answer.rawValue,
                sourceWasEndedAtCompletion: false,
                snapshotFormatVersion: 1
            ))
        }
        return snapshot
    }

    /// The totals a period was closed with (#89 slice 2). The newest period carries them so the
    /// capture shows both states on one screen: December states its income, expense and allocation
    /// with the record count behind each, and the two older periods say the totals are not recorded.
    private static func frozenTotals(
        start: String,
        end: String,
        rows: [(FrozenPeriodTotalsV1.Kind, String, String, Int)]
    ) throws -> String {
        try FrozenPeriodTotalsV1(
            periodStartISO: start,
            periodEndISO: end,
            rows: rows.map {
                FrozenPeriodTotalsV1.Row(
                    kind: $0.0,
                    currencyCode: $0.1,
                    amountCanonical: $0.2,
                    recordCount: $0.3
                )
            }
        ).canonicalJSON()
    }
}
#endif
