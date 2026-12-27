import Foundation
import SwiftData
import Testing
@testable import Account

/// #393: a completed period whose stored dates cannot be read must be reported, not dropped.
///
/// The read used to `continue` past such a lineage, so a finished account disappeared from Past
/// accounts and the list still looked complete. A failed read wearing the face of a shorter history
/// is the exact fault the issue is about, so it is tested here at the read rather than only through
/// the screen.
struct PastAccountsReadTests {
    @MainActor
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    @MainActor
    private func snapshot(
        into context: ModelContext,
        start: String,
        end: String,
        versionNumber: Int = 1
    ) -> CompletedAccountSnapshotRecord {
        let record = CompletedAccountSnapshotRecord(
            periodStartDateISO: start,
            periodEndDateISO: end,
            versionNumber: versionNumber,
            sourceWorkingAccountID: UUID()
        )
        context.insert(record)
        return record
    }

    @MainActor
    @Test("An unreadable period date is reported, not skipped")
    func unreadableDatesThrowInsteadOfDisappearing() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = snapshot(into: context, start: "not-a-date", end: "2027-01-31")

        #expect(throws: PastAccountsReadError.self) {
            _ = try AccountHistoryStore.pastAccountOverviews(in: context)
        }
    }

    @MainActor
    @Test("One unreadable period does not quietly shorten a list that also holds readable ones")
    func aGoodPeriodDoesNotHideABadOne() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = snapshot(into: context, start: "2026-12-01", end: "2026-12-31")
        _ = snapshot(into: context, start: "2027-01-01", end: "not-a-date", versionNumber: 1)

        #expect(throws: PastAccountsReadError.self) {
            _ = try AccountHistoryStore.pastAccountOverviews(in: context)
        }
    }

    @MainActor
    @Test("Readable periods still list, newest first, and an empty store is still empty")
    func readablePeriodsStillList() throws {
        let container = try makeContainer()
        let context = container.mainContext

        #expect(try AccountHistoryStore.pastAccountOverviews(in: context).isEmpty)

        _ = snapshot(into: context, start: "2026-12-01", end: "2026-12-31")
        _ = snapshot(into: context, start: "2027-01-01", end: "2027-01-31")

        let overviews = try AccountHistoryStore.pastAccountOverviews(in: context)
        #expect(overviews.count == 2)
        #expect(overviews.map(\.periodStartDateISO) == ["2027-01-01", "2026-12-01"])
    }
}
