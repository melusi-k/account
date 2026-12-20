import Foundation
import SwiftData
import Testing
@testable import Account

/// #89 slice 1: the historical summary read model, reconciled against the records it reads.
///
/// Every test here builds snapshots directly and then asserts the metric against a figure worked out
/// from those same records, which is what the contract's reconciliation rule asks for: a metric that
/// drifts from its source fails instead of looking plausible.
@MainActor
struct HistoricalSummaryTests {
    private func makeContainer() throws -> ModelContainer {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container
    }

    /// One completed period with the entries given. Returns the snapshot.
    @discardableResult
    private func period(
        _ context: ModelContext,
        start: String,
        end: String,
        version: Int = 1,
        entries: [(name: String, category: String, amount: String?, currency: String?, answer: AccountAnswer)]
    ) throws -> CompletedAccountSnapshotRecord {
        let snapshot = CompletedAccountSnapshotRecord(
            periodStartDateISO: start,
            periodEndDateISO: end,
            versionNumber: version,
            completedAt: Date(timeIntervalSince1970: 1_800_000_000),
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
        try context.save()
        return snapshot
    }

    // MARK: M1, M2

    @Test("The summary counts one period per lineage, and its answers over the period's own denominator")
    func periodsAndAnswers() throws {
        let context = try makeContainer().mainContext
        try period(context, start: "2026-11-01", end: "2026-11-30", entries: [
            ("Rent", "Housing", "9500", "ZAR", .kept),
            ("Groceries", "Food", "1200", "ZAR", .partlyKept),
            ("Gym", "Health", "450", "ZAR", .notKept)
        ])

        let summary = try HistoricalSummaryEngine.summary(in: context)

        #expect(summary.periodsRecorded == 1)
        let only = try #require(summary.periods.first)
        #expect(only.answers.kept == 1)
        #expect(only.answers.partlyKept == 1)
        #expect(only.answers.notKept == 1)
        #expect(only.entryCount == 3)
    }

    @Test("Only the latest completed version of a period is counted")
    func theLatestVersionWins() throws {
        let context = try makeContainer().mainContext
        try period(context, start: "2026-11-01", end: "2026-11-30", version: 1, entries: [
            ("Rent", "Housing", "9500", "ZAR", .kept)
        ])
        try period(context, start: "2026-11-01", end: "2026-11-30", version: 2, entries: [
            ("Rent", "Housing", "9500", "ZAR", .kept),
            ("Water", "Housing", "300", "ZAR", .kept)
        ])

        let summary = try HistoricalSummaryEngine.summary(in: context)

        #expect(summary.periodsRecorded == 1)
        let only = try #require(summary.periods.first)
        #expect(only.versionNumber == 2)
        #expect(only.entryCount == 2)
        #expect(only.committedByCurrency["ZAR"] == 9800)
    }

    // MARK: M3

    @Test("Committed amounts are summed per currency, and a currency is never added to another")
    func amountsPerCurrency() throws {
        let context = try makeContainer().mainContext
        try period(context, start: "2026-12-01", end: "2026-12-31", entries: [
            ("Rent", "Housing", "9500", "ZAR", .kept),
            ("Groceries", "Food", "1200", "ZAR", .kept),
            ("Streaming", "Subscriptions", "20", "USD", .kept)
        ])

        let summary = try HistoricalSummaryEngine.summary(in: context)
        let only = try #require(summary.periods.first)

        #expect(only.committedByCurrency["ZAR"] == 10700)
        #expect(only.committedByCurrency["USD"] == 20)
        #expect(only.currencyCodes == ["USD", "ZAR"])
    }

    @Test("An entry with no amount is left out of the sum and counted, never added as a zero")
    func anEntryWithoutAnAmountIsStated() throws {
        let context = try makeContainer().mainContext
        try period(context, start: "2026-12-01", end: "2026-12-31", entries: [
            ("Rent", "Housing", "9500", "ZAR", .kept),
            ("Unknown bill", "Other", nil, nil, .kept)
        ])

        let summary = try HistoricalSummaryEngine.summary(in: context)
        let only = try #require(summary.periods.first)

        #expect(only.committedByCurrency["ZAR"] == 9500)
        #expect(only.entriesWithoutAmount == 1)
        #expect(only.entryCount == 2)
    }

    // MARK: M4

    @Test("The category rows sum to the period's committed amount, per currency")
    func categoriesReconcileToTheTotal() throws {
        let context = try makeContainer().mainContext
        try period(context, start: "2026-12-01", end: "2026-12-31", entries: [
            ("Rent", "Housing", "9500", "ZAR", .kept),
            ("Water", "Housing", "300", "ZAR", .kept),
            ("Groceries", "Food", "1200", "ZAR", .partlyKept)
        ])

        let summary = try HistoricalSummaryEngine.summary(in: context)
        let only = try #require(summary.periods.first)

        let housing = try #require(only.categories.first { $0.categoryLabel == "Housing" })
        #expect(housing.amount == 9800)
        #expect(housing.entryCount == 2)

        var totalByCurrency: [String: Decimal] = [:]
        for row in only.categories {
            totalByCurrency[row.currencyCode, default: 0] += row.amount
        }
        #expect(totalByCurrency == only.committedByCurrency)
    }

    // MARK: M5, M6

    @Test("Two periods in the same currency are compared by difference, in that currency")
    func comparablePeriodsStateTheirChange() throws {
        let context = try makeContainer().mainContext
        try period(context, start: "2026-11-01", end: "2026-11-30", entries: [
            ("Rent", "Housing", "10000", "ZAR", .kept)
        ])
        try period(context, start: "2026-12-01", end: "2026-12-31", entries: [
            ("Rent", "Housing", "11150", "ZAR", .kept)
        ])

        let summary = try HistoricalSummaryEngine.summary(in: context)

        #expect(summary.comparison(at: 1) == .comparable(changes: ["ZAR": 1150]))
        #expect(summary.comparison(at: 0) == .noEarlierPeriod)
    }

    @Test("Two periods in different currencies are not compared, and the reason says why")
    func incomparablePeriodsAreRefused() throws {
        let context = try makeContainer().mainContext
        try period(context, start: "2026-11-01", end: "2026-11-30", entries: [
            ("Rent", "Housing", "10000", "ZAR", .kept)
        ])
        try period(context, start: "2026-12-01", end: "2026-12-31", entries: [
            ("Rent", "Housing", "10000", "ZAR", .kept),
            ("Streaming", "Subscriptions", "20", "USD", .kept)
        ])

        let summary = try HistoricalSummaryEngine.summary(in: context)
        guard case .notComparable(let reason) = summary.comparison(at: 1) else {
            Issue.record("Two periods with different currencies were compared.")
            return
        }
        #expect(reason.contains("USD"))
        #expect(reason.contains("ZAR"))
    }

    // MARK: The rule that keeps it historical

    @Test("A movement recorded later never changes a completed period's figures")
    func theLiveRegisterIsNeverRead() throws {
        let context = try makeContainer().mainContext
        try period(context, start: "2026-12-01", end: "2026-12-31", entries: [
            ("Rent", "Housing", "9500", "ZAR", .kept)
        ])
        let before = try HistoricalSummaryEngine.summary(in: context)

        // A movement in the same period, recorded after completion. The register is not the source,
        // so this is inserted straight into the store rather than through the capture path: the
        // point is that the summary ignores the register, not that the register validates.
        context.insert(TransactionRecord(
            kindRawValue: TransactionKind.expense.rawValue,
            amountCanonical: "500.00",
            currencyCode: "ZAR",
            dateISO: "2026-12-10",
            periodStartISO: "2026-12-01",
            periodEndISO: "2026-12-31",
            accountID: UUID(),
            descriptionText: "Late correction"
        ))
        try context.save()

        let after = try HistoricalSummaryEngine.summary(in: context)

        #expect(after == before)
        #expect(after.periods.first?.committedByCurrency["ZAR"] == 9500)
    }

    @Test("An unreadable answer still counts in the denominator")
    func unreadableAnswersStayInTheDenominator() throws {
        let context = try makeContainer().mainContext
        let snapshot = try period(context, start: "2026-12-01", end: "2026-12-31", entries: [
            ("Rent", "Housing", "9500", "ZAR", .kept)
        ])
        context.insert(CompletedAccountEntrySnapshotRecord(
            snapshotID: snapshot.id,
            originalCommitmentID: UUID(),
            commitmentName: "Mystery",
            commitmentKindRawValue: CommitmentKind.recurring.rawValue,
            categoryID: UUID(),
            categoryLabel: "Other",
            eligibleOccurrenceDatesJSON: "[]",
            amountCanonical: "100",
            currencyCode: "ZAR",
            answerRawValue: "not-an-answer",
            sourceWasEndedAtCompletion: false,
            snapshotFormatVersion: 1
        ))
        try context.save()

        let summary = try HistoricalSummaryEngine.summary(in: context)
        let only = try #require(summary.periods.first)

        #expect(only.entryCount == 2)
        #expect(only.answers.total == 1)
        #expect(only.committedByCurrency["ZAR"] == 9600)
    }
}
