import Foundation
import SwiftData
import Testing
@testable import Account

struct AccountAppTests {
    @Test
    func productNameIsStable() {
        #expect(AccountAppMetadata.productName == "account")
    }

    @Test
    func civilDateValidatesLeapDaysAndOrdersCalendarDates() throws {
        let leapDay = try CivilDate(iso8601: "2024-02-29")
        let followingDay = try CivilDate(iso8601: "2024-03-01")

        #expect(leapDay.iso8601 == "2024-02-29")
        #expect(leapDay < followingDay)
        #expect(throws: DomainValueError.invalidCivilDate) {
            try CivilDate(iso8601: "2025-02-29")
        }
        #expect(throws: DomainValueError.invalidCivilDate) {
            try CivilDate(iso8601: "2024-2-09")
        }
    }

    @Test
    func decimalAmountCanonicalizesWithoutLosingZeroOrCurrency() throws {
        let amount = try DecimalAmount(value: "00012.3400", currencyCode: "ZAR")
        let explicitZero = try DecimalAmount(value: "-0.00", currencyCode: "ZAR")
        let absent: DecimalAmount? = nil

        #expect(amount.canonicalValue == "12.34")
        #expect(amount.currencyCode == "ZAR")
        #expect(amount.decimalValue.description == "12.34")
        #expect(explicitZero.canonicalValue == "0")
        #expect(absent == nil)
        #expect(throws: DomainValueError.invalidCurrencyCode) {
            try DecimalAmount(value: "10", currencyCode: "zar")
        }
        #expect(throws: DomainValueError.invalidDecimal) {
            try DecimalAmount(value: "1e3", currencyCode: "ZAR")
        }
    }

    @MainActor
    @Test
    func schemaV1PersistsSourceAndImmutableSnapshotSeparately() throws {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: configuration
        )
        let context = container.mainContext

        let categoryID = UUID()
        let commitmentID = UUID()
        let workingAccountID = UUID()
        let snapshotID = UUID()

        let category = CategoryRecord(
            id: categoryID,
            kindRawValue: "starter",
            canonicalKey: "household",
            name: "Household"
        )
        let commitment = CommitmentRecord(
            id: commitmentID,
            name: "Rent",
            categoryID: categoryID,
            kindRawValue: CommitmentKind.onceOff.rawValue,
            dueDateISO: "2026-11-01",
            amountCanonical: "8500",
            currencyCode: "ZAR"
        )
        let workingAccount = WorkingAccountRecord(
            id: workingAccountID,
            periodStartDateISO: "2026-11-01",
            periodEndDateISO: "2026-11-30"
        )
        let entry = WorkingAccountEntryRecord(
            workingAccountID: workingAccountID,
            commitmentID: commitmentID,
            answerRawValue: AccountAnswer.kept.rawValue,
            note: "Paid in full"
        )
        let snapshot = CompletedAccountSnapshotRecord(
            id: snapshotID,
            periodStartDateISO: "2026-11-01",
            periodEndDateISO: "2026-11-30",
            versionNumber: 1,
            sourceWorkingAccountID: workingAccountID
        )
        let snapshotEntry = CompletedAccountEntrySnapshotRecord(
            snapshotID: snapshotID,
            originalCommitmentID: commitmentID,
            commitmentName: "Rent",
            commitmentKindRawValue: CommitmentKind.onceOff.rawValue,
            categoryID: categoryID,
            categoryLabel: "Household",
            dueDateISO: "2026-11-01",
            eligibleOccurrenceDatesJSON: "[\"2026-11-01\"]",
            amountCanonical: "8500",
            currencyCode: "ZAR",
            answerRawValue: AccountAnswer.kept.rawValue,
            note: "Paid in full"
        )

        context.insert(category)
        context.insert(commitment)
        context.insert(workingAccount)
        context.insert(entry)
        context.insert(snapshot)
        context.insert(snapshotEntry)
        try context.save()

        commitment.name = "Updated rent"
        try context.save()

        let fetchedCommitment = try #require(
            context.fetch(FetchDescriptor<CommitmentRecord>()).first
        )
        let fetchedSnapshotEntry = try #require(
            context.fetch(FetchDescriptor<CompletedAccountEntrySnapshotRecord>()).first
        )
        let fetchedWorkingEntry = try #require(
            context.fetch(FetchDescriptor<WorkingAccountEntryRecord>()).first
        )

        #expect(fetchedCommitment.name == "Updated rent")
        #expect(fetchedSnapshotEntry.commitmentName == "Rent")
        #expect(fetchedSnapshotEntry.note == "Paid in full")
        #expect(fetchedWorkingEntry.answerRawValue == AccountAnswer.kept.rawValue)
        #expect(fetchedWorkingEntry.entryKey == "\(workingAccountID.uuidString)|\(commitmentID.uuidString)")
    }


    @Test
    func pauseNormalizerMergesOverlappingAndTouchingIntervals() throws {
        let intervals = [
            try PauseIntervalValue(
                startDate: CivilDate(iso8601: "2026-01-01"),
                endDate: CivilDate(iso8601: "2026-01-05")
            ),
            try PauseIntervalValue(
                startDate: CivilDate(iso8601: "2026-01-05"),
                endDate: CivilDate(iso8601: "2026-01-08")
            ),
            try PauseIntervalValue(
                startDate: CivilDate(iso8601: "2026-01-10")
            ),
            try PauseIntervalValue(
                startDate: CivilDate(iso8601: "2026-01-11"),
                endDate: CivilDate(iso8601: "2026-01-12")
            )
        ]

        let normalized = PauseIntervalNormalizer.normalize(intervals)

        #expect(normalized.count == 2)
        #expect(normalized[0].startDate.iso8601 == "2026-01-01")
        #expect(normalized[0].endDate?.iso8601 == "2026-01-08")
        #expect(normalized[1].startDate.iso8601 == "2026-01-10")
        #expect(normalized[1].endDate == nil)
        #expect(throws: PersistenceOperationError.invalidPauseInterval) {
            try PauseIntervalValue(
                startDate: CivilDate(iso8601: "2026-01-05"),
                endDate: CivilDate(iso8601: "2026-01-05")
            )
        }
    }

    @MainActor
    @Test
    func deletingCommitmentRemovesWorkingEntriesButPreservesCompletedSnapshot() throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let categoryID = UUID()
        let commitmentID = UUID()
        let workingID = UUID()
        let snapshotID = UUID()

        context.insert(CategoryRecord(id: categoryID, kindRawValue: "starter", canonicalKey: "car", name: "Car"))
        context.insert(CommitmentRecord(
            id: commitmentID,
            name: "Insurance",
            categoryID: categoryID,
            kindRawValue: CommitmentKind.onceOff.rawValue
        ))
        context.insert(WorkingAccountRecord(
            id: workingID,
            periodStartDateISO: "2026-11-01",
            periodEndDateISO: "2026-11-30"
        ))
        context.insert(WorkingAccountEntryRecord(
            workingAccountID: workingID,
            commitmentID: commitmentID
        ))
        let completedWorkingID = UUID()
        context.insert(WorkingAccountRecord(
            id: completedWorkingID,
            periodStartDateISO: "2026-10-01",
            periodEndDateISO: "2026-10-31",
            statusRawValue: "completed"
        ))
        context.insert(WorkingAccountEntryRecord(
            workingAccountID: completedWorkingID,
            commitmentID: commitmentID,
            answerRawValue: AccountAnswer.kept.rawValue
        ))
        context.insert(CommitmentPauseIntervalRecord(
            commitmentID: commitmentID,
            startDateISO: "2026-11-10",
            endDateISO: "2026-11-12"
        ))
        context.insert(CompletedAccountSnapshotRecord(
            id: snapshotID,
            periodStartDateISO: "2026-10-01",
            periodEndDateISO: "2026-10-31",
            versionNumber: 1,
            sourceWorkingAccountID: UUID()
        ))
        context.insert(CompletedAccountEntrySnapshotRecord(
            snapshotID: snapshotID,
            originalCommitmentID: commitmentID,
            commitmentName: "Insurance",
            commitmentKindRawValue: CommitmentKind.onceOff.rawValue,
            categoryID: categoryID,
            categoryLabel: "Car",
            answerRawValue: AccountAnswer.kept.rawValue
        ))
        try context.save()

        try AccountPersistenceOperations.deleteCommitment(id: commitmentID, in: context)

        #expect(try context.fetch(FetchDescriptor<CommitmentRecord>()).isEmpty)
        let remainingEntries = try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
        #expect(remainingEntries.count == 1)
        #expect(remainingEntries.first?.workingAccountID == completedWorkingID)
        #expect(try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<CompletedAccountEntrySnapshotRecord>()).first?.commitmentName == "Insurance")
    }

    @MainActor
    @Test
    func emptyPeriodsDoNotCreateAccountsAndResumeReconcilesEntries() throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let start = try CivilDate(iso8601: "2026-11-01")
        let end = try CivilDate(iso8601: "2026-11-30")

        let emptyResult = try AccountPersistenceOperations.startOrResumeWorkingAccount(
            periodStartDate: start,
            periodEndDate: end,
            eligibleCommitmentIDs: [],
            in: context
        )
        #expect(emptyResult == nil)
        #expect(try context.fetch(FetchDescriptor<WorkingAccountRecord>()).isEmpty)

        let firstCommitmentID = UUID()
        let lateCommitmentID = UUID()
        let first = try #require(
            try AccountPersistenceOperations.startOrResumeWorkingAccount(
                periodStartDate: start,
                periodEndDate: end,
                eligibleCommitmentIDs: [firstCommitmentID],
                in: context
            )
        )
        let firstEntry = try #require(
            context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
                .first(where: { $0.commitmentID == firstCommitmentID })
        )
        try AccountPersistenceOperations.saveAnswer(
            entryID: firstEntry.id,
            answer: .kept,
            note: "Paid",
            in: context
        )

        let resumed = try #require(
            try AccountPersistenceOperations.startOrResumeWorkingAccount(
                periodStartDate: start,
                periodEndDate: end,
                eligibleCommitmentIDs: [firstCommitmentID, lateCommitmentID],
                in: context
            )
        )
        let entries = try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
        let retainedEntry = try #require(entries.first(where: { $0.commitmentID == firstCommitmentID }))
        let lateEntry = try #require(entries.first(where: { $0.commitmentID == lateCommitmentID }))

        #expect(resumed.id == first.id)
        #expect(entries.count == 2)
        #expect(retainedEntry.answerRawValue == AccountAnswer.kept.rawValue)
        #expect(retainedEntry.note == "Paid")
        #expect(lateEntry.answerRawValue == nil)

        try AccountPersistenceOperations.reconcileEntries(
            for: resumed,
            eligibleCommitmentIDs: [lateCommitmentID],
            in: context
        )
        let reconciled = try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
        #expect(reconciled.count == 1)
        #expect(reconciled.first?.commitmentID == lateCommitmentID)
    }

    @MainActor
    @Test
    func reopeningAfterSnapshotCreatesNextVersionInSameLineage() throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let start = try CivilDate(iso8601: "2026-11-01")
        let end = try CivilDate(iso8601: "2026-11-30")
        let priorSnapshotID = UUID()
        let sourceWorkingID = UUID()
        context.insert(CompletedAccountSnapshotRecord(
            id: priorSnapshotID,
            periodStartDateISO: start.iso8601,
            periodEndDateISO: end.iso8601,
            versionNumber: 1,
            sourceWorkingAccountID: sourceWorkingID
        ))
        try context.save()

        let reopened = try #require(
            try AccountPersistenceOperations.startOrResumeWorkingAccount(
                periodStartDate: start,
                periodEndDate: end,
                eligibleCommitmentIDs: [UUID()],
                in: context
            )
        )

        #expect(reopened.versionNumber == 2)
        #expect(reopened.parentSnapshotID == priorSnapshotID)
        #expect(reopened.periodLineageKey == WorkingAccountRecord.makePeriodLineageKey(
            calendarIdentity: "primary",
            startDateISO: start.iso8601,
            endDateISO: end.iso8601
        ))
    }

    @MainActor
    @Test
    func savingAnswerCannotMutateCompletedWorkingAccount() throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let workingID = UUID()
        let entryID = UUID()
        context.insert(WorkingAccountRecord(
            id: workingID,
            periodStartDateISO: "2026-10-01",
            periodEndDateISO: "2026-10-31",
            statusRawValue: "completed"
        ))
        context.insert(WorkingAccountEntryRecord(
            id: entryID,
            workingAccountID: workingID,
            commitmentID: UUID()
        ))
        try context.save()

        #expect(throws: PersistenceOperationError.workingAccountNotInProgress) {
            try AccountPersistenceOperations.saveAnswer(
                entryID: entryID,
                answer: .notKept,
                note: nil,
                in: context
            )
        }
    }

    @MainActor
    @Test
    func savingAnswerPersistsAnswerAndNoteTogether() throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let workingID = UUID()
        let entryID = UUID()
        context.insert(WorkingAccountRecord(
            id: workingID,
            periodStartDateISO: "2026-10-01",
            periodEndDateISO: "2026-10-31",
            statusRawValue: "inProgress"
        ))
        context.insert(WorkingAccountEntryRecord(
            id: entryID,
            workingAccountID: workingID,
            commitmentID: UUID()
        ))
        try context.save()

        let savedAt = Date(timeIntervalSince1970: 1_795_000_000)
        try AccountPersistenceOperations.saveAnswer(
            entryID: entryID,
            answer: .partlyKept,
            note: "Part paid",
            in: context,
            savedAt: savedAt
        )

        let entry = try #require(context.fetch(FetchDescriptor<WorkingAccountEntryRecord>()).first)
        #expect(entry.answerRawValue == AccountAnswer.partlyKept.rawValue)
        #expect(entry.note == "Part paid")
        #expect(entry.lastSavedAt == savedAt)
    }

    @MainActor
    @Test
    func categoryDeletionIsBlockedWhileAnActiveCommitmentReferencesIt() throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let categoryID = UUID()
        context.insert(CategoryRecord(id: categoryID, kindRawValue: "custom", name: "Subscriptions"))
        context.insert(CommitmentRecord(
            name: "Internet",
            categoryID: categoryID,
            kindRawValue: CommitmentKind.recurring.rawValue
        ))
        try context.save()

        #expect(throws: PersistenceOperationError.categoryHasActiveCommitments) {
            try AccountPersistenceOperations.deleteCategory(id: categoryID, in: context)
        }
        #expect(try context.fetch(FetchDescriptor<CategoryRecord>()).count == 1)
    }

    @MainActor
    @Test
    func periodLineageIsStableAcrossDistinctVersionIDs() throws {
        let first = WorkingAccountRecord(
            periodStartDateISO: "2026-11-01",
            periodEndDateISO: "2026-11-30",
            versionNumber: 1
        )
        let reopened = WorkingAccountRecord(
            periodStartDateISO: "2026-11-01",
            periodEndDateISO: "2026-11-30",
            versionNumber: 2,
            parentSnapshotID: UUID()
        )

        #expect(first.periodLineageKey == reopened.periodLineageKey)
        #expect(first.versionKey != reopened.versionKey)
        #expect(first.id != reopened.id)
    }


    @Test
    func accountingPeriodsClampMonthEndsAndRemainContinuous() throws {
        let january = try AccountingCalendarEngine.period(
            containing: try CivilDate(iso8601: "2027-01-31"),
            accountingDay: 31
        )
        let february = try AccountingCalendarEngine.period(
            containing: try CivilDate(iso8601: "2027-02-28"),
            accountingDay: 31
        )
        let march = try AccountingCalendarEngine.period(
            containing: try CivilDate(iso8601: "2027-03-31"),
            accountingDay: 31
        )

        #expect(january.startDate.iso8601 == "2027-01-31")
        #expect(january.endDate.iso8601 == "2027-02-27")
        #expect(february.startDate.iso8601 == "2027-02-28")
        #expect(february.endDate.iso8601 == "2027-03-30")
        #expect(march.startDate.iso8601 == "2027-03-31")
        #expect(march.endDate.iso8601 == "2027-04-29")

        let leapYear = try AccountingCalendarEngine.period(
            containing: try CivilDate(iso8601: "2028-02-29"),
            accountingDay: 31
        )
        #expect(leapYear.startDate.iso8601 == "2028-02-29")
        #expect(leapYear.endDate.iso8601 == "2028-03-30")
    }

    @Test
    func accountingDayChangeCreatesContinuousTransitionPeriod() throws {
        let current = try AccountingPeriod(
            startDate: try CivilDate(iso8601: "2027-01-25"),
            endDate: try CivilDate(iso8601: "2027-02-24")
        )
        let transition = try AccountingCalendarEngine.nextPeriod(
            after: current,
            accountingDay: 10
        )
        let regular = try AccountingCalendarEngine.nextPeriod(
            after: transition,
            accountingDay: 10
        )

        #expect(transition.startDate.iso8601 == "2027-02-25")
        #expect(transition.endDate.iso8601 == "2027-03-09")
        #expect(regular.startDate.iso8601 == "2027-03-10")
        #expect(regular.endDate.iso8601 == "2027-04-09")
    }

    @Test
    func monthlyAndYearlyRecurrenceRetainOriginalAnchorAfterClamping() throws {
        let monthlyPeriod = try AccountingPeriod(
            startDate: try CivilDate(iso8601: "2027-01-01"),
            endDate: try CivilDate(iso8601: "2027-03-31")
        )
        let monthly = CommitmentSchedule(
            kind: .recurring(
                anchorDate: try CivilDate(iso8601: "2027-01-31"),
                frequency: .monthly,
                interval: 1,
                activationDate: try CivilDate(iso8601: "2027-01-01")
            )
        )
        let monthlyDates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
            for: monthly,
            in: monthlyPeriod
        )
        #expect(monthlyDates.map(\.iso8601) == ["2027-01-31", "2027-02-28", "2027-03-31"])

        let yearlyPeriod = try AccountingPeriod(
            startDate: try CivilDate(iso8601: "2027-01-01"),
            endDate: try CivilDate(iso8601: "2028-12-31")
        )
        let yearly = CommitmentSchedule(
            kind: .recurring(
                anchorDate: try CivilDate(iso8601: "2024-02-29"),
                frequency: .yearly,
                interval: 1,
                activationDate: try CivilDate(iso8601: "2024-01-01")
            )
        )
        let yearlyDates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
            for: yearly,
            in: yearlyPeriod
        )
        #expect(yearlyDates.map(\.iso8601) == ["2027-02-28", "2028-02-29"])
    }

    @Test
    func weeklyEligibilityHonoursInclusivePauseAndExclusiveResume() throws {
        let period = try AccountingPeriod(
            startDate: try CivilDate(iso8601: "2027-01-01"),
            endDate: try CivilDate(iso8601: "2027-01-31")
        )
        let pause = try PauseIntervalValue(
            startDate: try CivilDate(iso8601: "2027-01-12"),
            endDate: try CivilDate(iso8601: "2027-01-26")
        )
        let schedule = CommitmentSchedule(
            kind: .recurring(
                anchorDate: try CivilDate(iso8601: "2027-01-05"),
                frequency: .weekly,
                interval: 1,
                activationDate: try CivilDate(iso8601: "2027-01-01")
            ),
            pauses: [pause]
        )
        let dates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
            for: schedule,
            in: period
        )
        #expect(dates.map(\.iso8601) == ["2027-01-05", "2027-01-26"])
    }

    @Test
    func endingRecurringCommitmentPreservesEarlierEligibleOccurrences() throws {
        let period = try AccountingPeriod(
            startDate: try CivilDate(iso8601: "2027-01-01"),
            endDate: try CivilDate(iso8601: "2027-01-31")
        )
        let schedule = CommitmentSchedule(
            kind: .recurring(
                anchorDate: try CivilDate(iso8601: "2027-01-05"),
                frequency: .weekly,
                interval: 1,
                activationDate: try CivilDate(iso8601: "2027-01-01")
            ),
            effectiveEndDate: try CivilDate(iso8601: "2027-01-20")
        )
        let dates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
            for: schedule,
            in: period
        )
        #expect(dates.map(\.iso8601) == ["2027-01-05", "2027-01-12", "2027-01-19"])
    }

    @Test
    func onceOffEligibilityUsesDueDateAndRejectsInvalidIntervals() throws {
        let period = try AccountingPeriod(
            startDate: try CivilDate(iso8601: "2027-01-01"),
            endDate: try CivilDate(iso8601: "2027-01-31")
        )
        let onceOff = CommitmentSchedule(kind: .onceOff(dueDate: try CivilDate(iso8601: "2027-01-20")))
        let outside = CommitmentSchedule(kind: .onceOff(dueDate: try CivilDate(iso8601: "2027-02-01")))

        #expect(try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: onceOff, in: period).count == 1)
        #expect(try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: outside, in: period).isEmpty)

        let invalid = CommitmentSchedule(
            kind: .recurring(
                anchorDate: try CivilDate(iso8601: "2027-01-05"),
                frequency: .weekly,
                interval: 0,
                activationDate: try CivilDate(iso8601: "2027-01-01")
            )
        )
        #expect(throws: AccountingCalendarError.invalidRecurrenceInterval) {
            try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: invalid, in: period)
        }
    }


    @Test
    func accountingDayTwentyNineAndThirtyRemainContinuousAcrossLeapAndCommonYears() throws {
        for (day, year, expectedStart, expectedEnd, expectedNextStart) in [
            (29, 2027, "2027-02-28", "2027-03-28", "2027-03-29"),
            (29, 2028, "2028-02-29", "2028-03-28", "2028-03-29"),
            (30, 2027, "2027-02-28", "2027-03-29", "2027-03-30"),
            (30, 2028, "2028-02-29", "2028-03-29", "2028-03-30")
        ] {
            let period = try AccountingCalendarEngine.period(
                containing: try CivilDate(year: year, month: 3, day: 1),
                accountingDay: day
            )
            #expect(period.startDate.iso8601 == expectedStart)
            #expect(period.endDate.iso8601 == expectedEnd)
            let next = try AccountingCalendarEngine.nextPeriod(after: period, accountingDay: day)
            #expect(next.startDate.iso8601 == expectedNextStart)
        }
    }

    @Test
    func fortnightlyAndMultiWeekIntervalsStayAnchored() throws {
        let period = try AccountingPeriod(
            startDate: try CivilDate(iso8601: "2027-01-01"),
            endDate: try CivilDate(iso8601: "2027-02-28")
        )
        let fortnightly = CommitmentSchedule(kind: .recurring(
            anchorDate: try CivilDate(iso8601: "2027-01-04"),
            frequency: .fortnightly,
            interval: 1,
            activationDate: try CivilDate(iso8601: "2027-01-01")
        ))
        let everyThreeWeeks = CommitmentSchedule(kind: .recurring(
            anchorDate: try CivilDate(iso8601: "2027-01-04"),
            frequency: .weekly,
            interval: 3,
            activationDate: try CivilDate(iso8601: "2027-01-01")
        ))
        #expect(try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: fortnightly, in: period).map(\.iso8601) ==
            ["2027-01-04", "2027-01-18", "2027-02-01", "2027-02-15"])
        #expect(try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: everyThreeWeeks, in: period).map(\.iso8601) ==
            ["2027-01-04", "2027-01-25", "2027-02-15"])
    }

    @Test
    func activationAndOpenEndedPauseFilterOccurrences() throws {
        let period = try AccountingPeriod(
            startDate: try CivilDate(iso8601: "2027-01-01"),
            endDate: try CivilDate(iso8601: "2027-01-31")
        )
        let openPause = try PauseIntervalValue(startDate: try CivilDate(iso8601: "2027-01-19"))
        let schedule = CommitmentSchedule(
            kind: .recurring(
                anchorDate: try CivilDate(iso8601: "2027-01-05"),
                frequency: .weekly,
                interval: 1,
                activationDate: try CivilDate(iso8601: "2027-01-12")
            ),
            pauses: [openPause]
        )
        #expect(try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: schedule, in: period).map(\.iso8601) ==
            ["2027-01-12"])
    }

    @Test
    func overlappingAndTouchingPausesAreNormalizedWithoutReactivatingCadence() throws {
        let first = try PauseIntervalValue(
            startDate: try CivilDate(iso8601: "2027-01-12"),
            endDate: try CivilDate(iso8601: "2027-01-26")
        )
        let second = try PauseIntervalValue(
            startDate: try CivilDate(iso8601: "2027-01-19"),
            endDate: try CivilDate(iso8601: "2027-02-02")
        )
        let touching = try PauseIntervalValue(
            startDate: try CivilDate(iso8601: "2027-02-02"),
            endDate: try CivilDate(iso8601: "2027-02-09")
        )
        let normalized = PauseIntervalNormalizer.normalize([first, second, touching])
        #expect(normalized.count == 1)
        #expect(normalized[0].startDate.iso8601 == "2027-01-12")
        #expect(normalized[0].endDate?.iso8601 == "2027-02-09")
    }


    @Test
    func recurrenceExamplesMatchAcceptanceCalendarAnchors() throws {
        let period = try AccountingPeriod(
            startDate: try CivilDate(iso8601: "2027-01-01"),
            endDate: try CivilDate(iso8601: "2027-12-31")
        )
        let activation = try CivilDate(iso8601: "2027-01-01")

        let weekly = CommitmentSchedule(kind: .recurring(
            anchorDate: try CivilDate(iso8601: "2027-01-05"),
            frequency: .weekly,
            interval: 1,
            activationDate: activation
        ))
        let fortnightly = CommitmentSchedule(kind: .recurring(
            anchorDate: try CivilDate(iso8601: "2027-01-05"),
            frequency: .fortnightly,
            interval: 1,
            activationDate: activation
        ))
        let monthly = CommitmentSchedule(kind: .recurring(
            anchorDate: try CivilDate(iso8601: "2027-01-15"),
            frequency: .monthly,
            interval: 1,
            activationDate: activation
        ))
        let yearly = CommitmentSchedule(kind: .recurring(
            anchorDate: try CivilDate(iso8601: "2027-01-15"),
            frequency: .yearly,
            interval: 1,
            activationDate: activation
        ))

        #expect(try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: weekly, in: period).map(\.iso8601).prefix(4) ==
            ["2027-01-05", "2027-01-12", "2027-01-19", "2027-01-26"])
        #expect(try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: fortnightly, in: period).map(\.iso8601).prefix(4) ==
            ["2027-01-05", "2027-01-19", "2027-02-02", "2027-02-16"])
        #expect(try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: monthly, in: period).map(\.iso8601).prefix(3) ==
            ["2027-01-15", "2027-02-15", "2027-03-15"])
        #expect(try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: yearly, in: period).map(\.iso8601) ==
            ["2027-01-15"])
    }

    @Test
    func monthlyTwentyNineThirtyAndThirtyFirstAnchorsDoNotDrift() throws {
        let period2027 = try AccountingPeriod(
            startDate: try CivilDate(iso8601: "2027-01-01"),
            endDate: try CivilDate(iso8601: "2027-05-31")
        )
        let activation2027 = try CivilDate(iso8601: "2027-01-01")
        let expected2027: [Int: [String]] = [
            29: ["2027-01-29", "2027-02-28", "2027-03-29", "2027-04-29", "2027-05-29"],
            30: ["2027-01-30", "2027-02-28", "2027-03-30", "2027-04-30", "2027-05-30"],
            31: ["2027-01-31", "2027-02-28", "2027-03-31", "2027-04-30", "2027-05-31"]
        ]

        for day in 29...31 {
            let schedule = CommitmentSchedule(kind: .recurring(
                anchorDate: try CivilDate(year: 2027, month: 1, day: day),
                frequency: .monthly,
                interval: 1,
                activationDate: activation2027
            ))
            let actual = try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: schedule, in: period2027).map(\.iso8601)
            #expect(actual == expected2027[day])
        }

        let leapPeriod = try AccountingPeriod(
            startDate: try CivilDate(iso8601: "2028-01-01"),
            endDate: try CivilDate(iso8601: "2028-05-31")
        )
        let leapExpected: [Int: [String]] = [
            29: ["2028-01-29", "2028-02-29", "2028-03-29", "2028-04-29", "2028-05-29"],
            30: ["2028-01-30", "2028-02-29", "2028-03-30", "2028-04-30", "2028-05-30"],
            31: ["2028-01-31", "2028-02-29", "2028-03-31", "2028-04-30", "2028-05-31"]
        ]
        for day in 29...31 {
            let schedule = CommitmentSchedule(kind: .recurring(
                anchorDate: try CivilDate(year: 2028, month: 1, day: day),
                frequency: .monthly,
                interval: 1,
                activationDate: try CivilDate(iso8601: "2028-01-01")
            ))
            let actual = try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: schedule, in: leapPeriod).map(\.iso8601)
            #expect(actual == leapExpected[day])
        }
    }

    @Test
    func leapDayYearlyRecurrenceReturnsToFebruaryTwentyNineIn2032() throws {
        let period = try AccountingPeriod(
            startDate: try CivilDate(iso8601: "2028-01-01"),
            endDate: try CivilDate(iso8601: "2032-12-31")
        )
        let schedule = CommitmentSchedule(kind: .recurring(
            anchorDate: try CivilDate(iso8601: "2028-02-29"),
            frequency: .yearly,
            interval: 1,
            activationDate: try CivilDate(iso8601: "2028-01-01")
        ))
        let dates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: schedule, in: period)
        #expect(dates.map(\.iso8601) == [
            "2028-02-29", "2029-02-28", "2030-02-28", "2031-02-28", "2032-02-29"
        ])
    }

    @Test
    func firstAndTwentyFifthAccountingDaysProduceExactInclusivePeriods() throws {
        let dayOne = try AccountingCalendarEngine.period(
            containing: try CivilDate(iso8601: "2027-01-15"),
            accountingDay: 1
        )
        let dayTwentyFive = try AccountingCalendarEngine.period(
            containing: try CivilDate(iso8601: "2027-02-01"),
            accountingDay: 25
        )
        #expect(dayOne.startDate.iso8601 == "2027-01-01")
        #expect(dayOne.endDate.iso8601 == "2027-01-31")
        #expect(dayTwentyFive.startDate.iso8601 == "2027-01-25")
        #expect(dayTwentyFive.endDate.iso8601 == "2027-02-24")
    }

    @Test
    func dayThirtyOnePeriodsMatchCommonAndLeapYearAcceptanceExamples() throws {
        let examples: [(String, String, String)] = [
            ("2027-01-31", "2027-02-27", "2027-02-28"),
            ("2027-02-28", "2027-03-30", "2027-03-31"),
            ("2027-03-31", "2027-04-29", "2027-04-30"),
            ("2028-01-31", "2028-02-28", "2028-02-29"),
            ("2028-02-29", "2028-03-30", "2028-03-31"),
            ("2028-03-31", "2028-04-29", "2028-04-30")
        ]
        for (start, end, nextStart) in examples {
            let period = try AccountingCalendarEngine.period(
                containing: try CivilDate(iso8601: start),
                accountingDay: 31
            )
            #expect(period.startDate.iso8601 == start)
            #expect(period.endDate.iso8601 == end)
            let next = try AccountingCalendarEngine.nextPeriod(after: period, accountingDay: 31)
            #expect(next.startDate.iso8601 == nextStart)
        }
    }

    @Test
    func accountingDayChangeKeepsExistingPeriodThenBridgesThenSettlesIntoNewCadence() throws {
        let existing = try AccountingPeriod(
            startDate: try CivilDate(iso8601: "2027-01-25"),
            endDate: try CivilDate(iso8601: "2027-02-24")
        )
        let bridge = try AccountingCalendarEngine.nextPeriod(after: existing, accountingDay: 10)
        let firstRegular = try AccountingCalendarEngine.nextPeriod(after: bridge, accountingDay: 10)
        let secondRegular = try AccountingCalendarEngine.nextPeriod(after: firstRegular, accountingDay: 10)

        #expect(existing.startDate.iso8601 == "2027-01-25")
        #expect(existing.endDate.iso8601 == "2027-02-24")
        #expect(bridge.startDate.iso8601 == "2027-02-25")
        #expect(bridge.endDate.iso8601 == "2027-03-09")
        #expect(firstRegular.startDate.iso8601 == "2027-03-10")
        #expect(firstRegular.endDate.iso8601 == "2027-04-09")
        #expect(secondRegular.startDate.iso8601 == "2027-04-10")
        #expect(secondRegular.endDate.iso8601 == "2027-05-09")
    }

    @Test
    func integratedEligibilityPreservesEarlierOccurrencesAcrossPauseAndEndChanges() throws {
        let period = try AccountingPeriod(
            startDate: try CivilDate(iso8601: "2027-01-01"),
            endDate: try CivilDate(iso8601: "2027-01-31")
        )
        let recurring = CommitmentSchedule(
            kind: .recurring(
                anchorDate: try CivilDate(iso8601: "2027-01-05"),
                frequency: .weekly,
                interval: 1,
                activationDate: try CivilDate(iso8601: "2027-01-01")
            ),
            effectiveEndDate: try CivilDate(iso8601: "2027-01-26"),
            pauses: [
                try PauseIntervalValue(
                    startDate: try CivilDate(iso8601: "2027-01-12"),
                    endDate: try CivilDate(iso8601: "2027-01-19")
                )
            ]
        )
        let onceOff = CommitmentSchedule(kind: .onceOff(dueDate: try CivilDate(iso8601: "2027-01-20")))
        let recurringDates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: recurring, in: period)
        let onceOffDates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: onceOff, in: period)

        #expect(recurringDates.map(\.iso8601) == ["2027-01-05", "2027-01-19", "2027-01-26"])
        #expect(onceOffDates.map(\.iso8601) == ["2027-01-20"])
    }

}

