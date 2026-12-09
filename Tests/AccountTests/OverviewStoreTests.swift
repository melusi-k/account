import Foundation
import SwiftData
import Testing
@testable import Account

@MainActor
struct OverviewStoreTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container.mainContext
    }

    private func date(_ iso: String) throws -> CivilDate {
        try CivilDate(iso8601: iso)
    }

    @discardableResult
    private func addOnceOff(
        in context: ModelContext,
        name: String,
        due: String,
        ended: String? = nil
    ) throws -> CommitmentRecord {
        let record = CommitmentRecord(
            name: name,
            categoryID: UUID(),
            kindRawValue: CommitmentKind.onceOff.rawValue,
            dueDateISO: due,
            amountCanonical: "100",
            currencyCode: "ZAR",
            effectiveEndDateISO: ended
        )
        context.insert(record)
        try context.save()
        return record
    }

    private func addPause(
        in context: ModelContext,
        for record: CommitmentRecord,
        start: String,
        end: String?
    ) throws {
        context.insert(CommitmentPauseIntervalRecord(
            commitmentID: record.id,
            startDateISO: start,
            endDateISO: end
        ))
        try context.save()
    }

    @Test func nextDueIsTheSoonestThreeFromTodayOnward() throws {
        let context = try makeContext()
        try addOnceOff(in: context, name: "Past", due: "2027-01-05")
        try addOnceOff(in: context, name: "D", due: "2027-02-01")
        try addOnceOff(in: context, name: "A", due: "2027-01-12")
        try addOnceOff(in: context, name: "C", due: "2027-01-30")
        try addOnceOff(in: context, name: "B", due: "2027-01-20")
        let summary = try OverviewStore.summary(today: date("2027-01-10"), accountingDay: 1, in: context)
        #expect(summary.nextDue.map(\.commitmentName) == ["A", "B", "C"])
    }

    @Test func nothingScheduledGivesAnEmptyNextDue() throws {
        let context = try makeContext()
        try addOnceOff(in: context, name: "Past", due: "2027-01-05")
        let summary = try OverviewStore.summary(today: date("2027-01-10"), accountingDay: 1, in: context)
        #expect(summary.nextDue.isEmpty)
    }

    @Test func activeCountLeavesOutEndedCommitments() throws {
        let context = try makeContext()
        try addOnceOff(in: context, name: "Live", due: "2027-01-20")
        try addOnceOff(in: context, name: "Done", due: "2027-01-20", ended: "2027-01-08")
        let summary = try OverviewStore.summary(today: date("2027-01-10"), accountingDay: 1, in: context)
        #expect(summary.activeCount == 1)
    }

    @Test func anOpenPauseCountsAsPaused() throws {
        let context = try makeContext()
        let record = try addOnceOff(in: context, name: "Gym", due: "2027-01-20")
        try addPause(in: context, for: record, start: "2027-01-05", end: nil)
        let summary = try OverviewStore.summary(today: date("2027-01-10"), accountingDay: 1, in: context)
        #expect(summary.pausedCount == 1)
    }

    @Test func aPauseThatHasEndedOrNotStartedDoesNotCount() throws {
        let context = try makeContext()
        let record = try addOnceOff(in: context, name: "Gym", due: "2027-01-20")
        try addPause(in: context, for: record, start: "2026-12-01", end: "2027-01-01")
        try addPause(in: context, for: record, start: "2027-02-01", end: nil)
        let summary = try OverviewStore.summary(today: date("2027-01-10"), accountingDay: 1, in: context)
        #expect(summary.pausedCount == 0)
    }

    @Test func aSkippedOccurrenceIsNotAPause() throws {
        let context = try makeContext()
        let record = try addOnceOff(in: context, name: "Gym", due: "2027-01-20")
        try addPause(in: context, for: record, start: "2027-01-10", end: "2027-01-11")
        let summary = try OverviewStore.summary(today: date("2027-01-10"), accountingDay: 1, in: context)
        #expect(summary.pausedCount == 0)
    }

    @Test func aCommitmentWithTwoPausesCountsOnce() throws {
        let context = try makeContext()
        let record = try addOnceOff(in: context, name: "Gym", due: "2027-01-20")
        try addPause(in: context, for: record, start: "2027-01-01", end: "2027-01-20")
        try addPause(in: context, for: record, start: "2027-01-05", end: nil)
        let summary = try OverviewStore.summary(today: date("2027-01-10"), accountingDay: 1, in: context)
        #expect(summary.pausedCount == 1)
    }

    @Test func periodCountsComeFromTheUnfinishedAccount() throws {
        let context = try makeContext()
        let first = try addOnceOff(in: context, name: "A", due: "2027-01-12")
        let second = try addOnceOff(in: context, name: "B", due: "2027-01-20")
        let account = WorkingAccountRecord(periodStartDateISO: "2027-01-01", periodEndDateISO: "2027-01-31")
        context.insert(account)
        context.insert(WorkingAccountEntryRecord(
            workingAccountID: account.id, commitmentID: first.id, answerRawValue: "paid"
        ))
        context.insert(WorkingAccountEntryRecord(workingAccountID: account.id, commitmentID: second.id))
        try context.save()
        let summary = try OverviewStore.summary(today: date("2027-01-10"), accountingDay: 1, in: context)
        #expect(summary.dueThisPeriod == 2)
        #expect(summary.answeredThisPeriod == 1)
        #expect(summary.periodIsCompleted == false)
    }

    @Test func aPeriodWithoutAnAccountYetHasNothingAnswered() throws {
        let context = try makeContext()
        try addOnceOff(in: context, name: "A", due: "2027-01-12")
        let summary = try OverviewStore.summary(today: date("2027-01-10"), accountingDay: 1, in: context)
        #expect(summary.dueThisPeriod == 1)
        #expect(summary.answeredThisPeriod == 0)
    }

    @Test func loadingTheOverviewChangesNothing() throws {
        let context = try makeContext()
        try addOnceOff(in: context, name: "A", due: "2027-01-12")
        _ = try OverviewStore.summary(today: date("2027-01-10"), accountingDay: 1, in: context)
        #expect(context.hasChanges == false)
        #expect(try context.fetch(FetchDescriptor<WorkingAccountRecord>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>()).isEmpty)
    }
}

