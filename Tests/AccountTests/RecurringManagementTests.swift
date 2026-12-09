import Foundation
import SwiftData
import Testing
@testable import Account

@MainActor
struct RecurringManagementTests {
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

    /// Monthly on the 15th, active from 1 Jan 2027.
    private func addMonthly(in context: ModelContext, ended: String? = nil) throws -> CommitmentRecord {
        let record = CommitmentRecord(
            name: "Rent",
            categoryID: UUID(),
            kindRawValue: CommitmentKind.recurring.rawValue,
            dueDateISO: "2027-01-15",
            activationDateISO: "2027-01-01",
            recurrenceFrequencyRawValue: RecurrenceFrequency.monthly.rawValue,
            recurrenceInterval: 1,
            recurrenceAnchorISO: "2027-01-15",
            recurrenceAnchorDay: 15,
            recurrenceAnchorMonth: 1,
            amountCanonical: "8500",
            currencyCode: "ZAR",
            effectiveEndDateISO: ended
        )
        context.insert(record)
        try context.save()
        return record
    }

    private func upcoming(_ record: CommitmentRecord, in context: ModelContext, from: String, count: Int) throws -> [UpcomingOccurrence] {
        let pauses = try CommitmentManagement.storedPauseValues(for: record.id, in: context)
        return try RecurringOccurrences.upcoming(for: record, pauses: pauses, from: date(from), count: count)
    }

    @Test func addingDaysCrossesMonthYearAndLeapDay() throws {
        #expect(try date("2027-02-28").addingDays(1) == date("2027-03-01"))
        #expect(try date("2028-02-28").addingDays(1) == date("2028-02-29"))
        #expect(try date("2026-12-31").addingDays(1) == date("2027-01-01"))
    }

    @Test func upcomingListsTheNextOccurrencesInOrder() throws {
        let context = try makeContext()
        let record = try addMonthly(in: context)
        let result = try upcoming(record, in: context, from: "2027-01-10", count: 3)
        #expect(result.map(\.date.iso8601) == ["2027-01-15", "2027-02-15", "2027-03-15"])
        #expect(result.allSatisfy { !$0.isSkipped })
    }

    @Test func occurrencesAfterAnEndDateNeverAppear() throws {
        let context = try makeContext()
        let record = try addMonthly(in: context, ended: "2027-02-20")
        let result = try upcoming(record, in: context, from: "2027-01-10", count: 6)
        #expect(result.map(\.date.iso8601) == ["2027-01-15", "2027-02-15"])
    }

    @Test func skippingRemovesOnlyThatOccurrence() throws {
        let context = try makeContext()
        let record = try addMonthly(in: context)
        try CommitmentManagement.skipOccurrence(
            commitmentID: record.id, on: date("2027-02-15"), today: date("2027-01-10"), in: context
        )
        let result = try upcoming(record, in: context, from: "2027-01-10", count: 3)
        #expect(result.map(\.date.iso8601) == ["2027-01-15", "2027-02-15", "2027-03-15"])
        #expect(result.map(\.isSkipped) == [false, true, false])
        // The monthly eligibility the accounts use agrees: February has nothing due.
        let january = try AccountingPeriod(startDate: date("2027-01-01"), endDate: date("2027-01-31"))
        let february = try AccountingPeriod(startDate: date("2027-02-01"), endDate: date("2027-02-28"))
        let march = try AccountingPeriod(startDate: date("2027-03-01"), endDate: date("2027-03-31"))
        #expect(try MonthlyAccountStore.eligibleSet(in: january, in: context).count == 1)
        #expect(try MonthlyAccountStore.eligibleSet(in: february, in: context).isEmpty)
        #expect(try MonthlyAccountStore.eligibleSet(in: march, in: context).count == 1)
    }

    @Test func skippingStoresOneDayAndChangesNothingElse() throws {
        let context = try makeContext()
        let record = try addMonthly(in: context)
        let updatedAt = record.updatedAt
        try CommitmentManagement.skipOccurrence(
            commitmentID: record.id, on: date("2027-02-15"), today: date("2027-01-10"), in: context
        )
        let pauses = try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>())
        #expect(pauses.count == 1)
        #expect(pauses.first?.startDateISO == "2027-02-15")
        #expect(pauses.first?.endDateISO == "2027-02-16")
        #expect(record.updatedAt == updatedAt)
        #expect(record.amountCanonical == "8500")
        #expect(record.effectiveEndDateISO == nil)
        #expect(try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>()).isEmpty)
    }

    @Test func skippingTwiceStoresOnePause() throws {
        let context = try makeContext()
        let record = try addMonthly(in: context)
        let today = try date("2027-01-10")
        try CommitmentManagement.skipOccurrence(commitmentID: record.id, on: date("2027-02-15"), today: today, in: context)
        try CommitmentManagement.skipOccurrence(commitmentID: record.id, on: date("2027-02-15"), today: today, in: context)
        #expect(try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>()).count == 1)
    }

    @Test func restoringPutsTheOccurrenceBack() throws {
        let context = try makeContext()
        let record = try addMonthly(in: context)
        let today = try date("2027-01-10")
        try CommitmentManagement.skipOccurrence(commitmentID: record.id, on: date("2027-02-15"), today: today, in: context)
        try CommitmentManagement.restoreOccurrence(commitmentID: record.id, on: date("2027-02-15"), in: context)
        let result = try upcoming(record, in: context, from: "2027-01-10", count: 3)
        #expect(result.allSatisfy { !$0.isSkipped })
        #expect(try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>()).isEmpty)
    }

    @Test func aPassedDateCannotBeSkipped() throws {
        let context = try makeContext()
        let record = try addMonthly(in: context)
        #expect(throws: CommitmentManagementError.occurrenceAlreadyPassed) {
            try CommitmentManagement.skipOccurrence(
                commitmentID: record.id, on: date("2027-02-15"), today: date("2027-02-20"), in: context
            )
        }
        #expect(try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>()).isEmpty)
    }

    @Test func aDateThatIsNotAnOccurrenceCannotBeSkipped() throws {
        let context = try makeContext()
        let record = try addMonthly(in: context)
        #expect(throws: CommitmentManagementError.notAScheduledOccurrence) {
            try CommitmentManagement.skipOccurrence(
                commitmentID: record.id, on: date("2027-02-16"), today: date("2027-01-10"), in: context
            )
        }
        #expect(try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>()).isEmpty)
    }

    @Test func aOnceOffCannotBeSkipped() throws {
        let context = try makeContext()
        let record = CommitmentRecord(
            name: "Car service",
            categoryID: UUID(),
            kindRawValue: CommitmentKind.onceOff.rawValue,
            dueDateISO: "2027-02-15"
        )
        context.insert(record)
        try context.save()
        #expect(throws: CommitmentManagementError.notARecurringCommitment) {
            try CommitmentManagement.skipOccurrence(
                commitmentID: record.id, on: date("2027-02-15"), today: date("2027-01-10"), in: context
            )
        }
    }

    @Test func skippingTheOnlyOccurrenceInAnUnfinishedAccountRemovesItsEntryAndRestoreBringsItBack() throws {
        let context = try makeContext()
        let record = try addMonthly(in: context)
        let account = WorkingAccountRecord(periodStartDateISO: "2027-02-01", periodEndDateISO: "2027-02-28")
        context.insert(account)
        context.insert(WorkingAccountEntryRecord(workingAccountID: account.id, commitmentID: record.id))
        try context.save()

        try CommitmentManagement.skipOccurrence(
            commitmentID: record.id, on: date("2027-02-15"), today: date("2027-01-10"), in: context
        )
        #expect(try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>()).isEmpty)

        try CommitmentManagement.restoreOccurrence(commitmentID: record.id, on: date("2027-02-15"), in: context)
        let entries = try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
        #expect(entries.count == 1)
        #expect(entries.first?.answerRawValue == nil)
    }
}

