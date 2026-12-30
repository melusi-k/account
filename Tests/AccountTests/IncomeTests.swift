import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-03 (issue #78): income sources, expected income events and the receipts that arrive,
/// mapped to the issue's five acceptance criteria plus the V2 to V3 migration. The line these
/// tests hold: an expectation is never money, and a period that is closed stays closed.
@MainActor
struct IncomeTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

    // MARK: Fixtures

    private func makeContainer() throws -> ModelContainer {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container
    }

    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func amount(_ value: String, _ currencyCode: String = "ZAR") throws -> DecimalAmount {
        try DecimalAmount(value: value, currencyCode: currencyCode)
    }

    private func period(containing iso8601: String, accountingDay: Int = 1) throws -> AccountingPeriod {
        try AccountingCalendarEngine.period(containing: date(iso8601), accountingDay: accountingDay)
    }

    @discardableResult
    private func monthlySource(
        _ context: ModelContext,
        name: String = "Salary",
        amount value: String = "5000.00",
        nextExpected: String? = "2026-01-05"
    ) throws -> IncomeSourceRecord {
        let next = try nextExpected.map { try date($0) }
        return try IncomeManagement.createSource(
            name: name,
            expectedAmount: try amount(value),
            frequency: .monthly,
            nextExpectedDate: next,
            in: context
        )
    }

    @discardableResult
    private func event(
        _ context: ModelContext,
        sourceID: UUID? = nil,
        expected: String,
        amount value: String? = nil,
        accountingDay: Int = 1
    ) throws -> ExpectedIncomeEventRecord {
        try IncomeManagement.createEvent(
            sourceID: sourceID,
            expectedDate: try date(expected),
            amount: try value.map { try amount($0) },
            note: nil,
            accountingDay: accountingDay,
            in: context
        )
    }

    @discardableResult
    private func receipt(
        _ context: ModelContext,
        eventID: UUID?,
        amount value: String,
        date received: String,
        accountingDay: Int = 1
    ) throws -> TransactionRecord {
        if let eventID {
            return try IncomeManagement.recordReceipt(
                expectedEventID: eventID,
                amount: try amount(value),
                date: try date(received),
                note: nil,
                accountingDay: accountingDay,
                in: context
            )
        }
        return try IncomeManagement.recordUnlinkedReceipt(
            amount: try amount(value),
            date: try date(received),
            note: nil,
            accountingDay: accountingDay,
            in: context
        )
    }

    /// A commitment due inside a period, which is what makes that period eligible for a monthly
    /// account: `MonthlyAccountStore.begin` returns nil for a period with nothing to account for
    /// (Decisions 88-89), so a completed account needs one.
    private func onceOffCommitment(_ context: ModelContext, name: String, due: String) throws -> CommitmentRecord {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let starter = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = starter.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date(due)
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        return try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
    }

    // MARK: #482: an ordinary receipt edit

    /// #482: an ordinary receipt amount edit - 20 recorded, then 25 saved, in the same open period -
    /// put up the app's own error alert and kept the old value. The gating UI test could only see
    /// that the value had not changed two steps later; the app's words were gone by then.
    ///
    /// This is the same edit against the model, with no simulator and no field. If it passes, the
    /// save path is not what refused the edit, and the fault is above it - in what the field hands
    /// down. If it throws, the reason it throws is the cause.
    @Test("#482: a receipt edit from 20 to 25 in an open period stores the new value and keeps the currency")
    func anOrdinaryReceiptEditStoresTheNewAmount() throws {
        let container = try makeContainer()
        let context = container.mainContext
        // A non-ZAR receipt on purpose: a currency check between two ZAR amounts would pass against an
        // implementation that reset every edited receipt to the app's default currency.
        let recorded = try IncomeManagement.recordUnlinkedReceipt(
            amount: try amount("20", "USD"),
            date: try date("2026-01-07"),
            note: nil,
            accountingDay: 1,
            in: context
        )
        #expect(Decimal(string: recorded.amountCanonical) == Decimal(20))
        // Snapshots, not references. `recorded` is the same managed object the update mutates, so
        // comparing against it afterwards would compare the object with itself and pass whatever the
        // update did - which is what the first version of this test did.
        let currencyBefore = recorded.currencyCode
        let periodStartBefore = recorded.periodStartISO
        let periodEndBefore = recorded.periodEndISO
        let receiptID = recorded.id

        try IncomeManagement.updateReceipt(
            id: receiptID,
            amount: try amount("25", "USD"),
            date: try date("2026-01-07"),
            note: nil,
            accountingDay: 1,
            in: context,
            now: t0
        )

        let reread = try #require(
            try context.fetch(
                FetchDescriptor<TransactionRecord>(predicate: #Predicate { $0.id == receiptID })
            ).first
        )
        #expect(Decimal(string: reread.amountCanonical) == Decimal(25), "The edited amount did not reach the record.")
        #expect(reread.currencyCode == currencyBefore, "An amount edit must not change the currency.")
        #expect(reread.periodStartISO == periodStartBefore, "The edit moved the receipt to another period.")
        #expect(reread.periodEndISO == periodEndBefore, "The edit moved the receipt to another period.")
    }

    // MARK: AC-041: several sources, including once-off income

    @Test func severalSourcesAndOnceOffExpectationsLiveSideBySide() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let salary = try monthlySource(context)
        let freelance = try IncomeManagement.createSource(
            name: "Freelance",
            expectedAmount: nil,
            frequency: .irregular,
            nextExpectedDate: nil,
            in: context
        )
        let salaryEvent = try event(context, sourceID: salary.id, expected: "2026-01-05")
        let freelanceEvent = try event(context, sourceID: freelance.id, expected: "2026-01-12")
        let onceOff = try event(context, expected: "2026-01-20", amount: "1200.00")

        #expect(try IncomeManagement.sources(in: context).count == 2)
        #expect(freelance.frequency == .irregular)
        #expect(freelance.isPaused, "an irregular source with no next date is paused, not ended")
        #expect(salaryEvent.expectedAmount?.canonicalValue == "5000")
        #expect(freelanceEvent.expectedAmount == nil, "a variable source expects no fixed amount")
        #expect(onceOff.sourceID == nil)
        #expect(onceOff.expectedAmount?.canonicalValue == "1200")
    }

    // MARK: AC-042: an expectation is never counted as money

    @Test func expectationIsNeverCountedAsReceived() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let source = try monthlySource(context)
        let expected = try event(context, sourceID: source.id, expected: "2026-01-05")
        let january = try period(containing: "2026-01-15")

        #expect(try IncomeManagement.expectedTotals(in: context, period: january) == ["ZAR": Decimal(5000)])
        #expect(try IncomeManagement.receivedTotals(in: context, period: january).isEmpty)

        let summary = try IncomeManagement.summary(
            forEventID: expected.id,
            today: try date("2026-01-06"),
            in: context
        )
        #expect(summary.state == .expected)
        #expect(summary.receiptCount == 0)
        #expect(summary.receivedTotals.isEmpty)
        #expect(summary.received(in: "ZAR") == nil)

        _ = try receipt(context, eventID: expected.id, amount: "5000.00", date: "2026-01-05")

        // Only now is anything received, and the expectation itself never moved.
        #expect(try IncomeManagement.receivedTotals(in: context, period: january) == ["ZAR": Decimal(5000)])
        #expect(try IncomeManagement.expectedTotals(in: context, period: january) == ["ZAR": Decimal(5000)])
        #expect(expected.expectedAmountCanonical == "5000")
    }

    // MARK: AC-043: partial, late, missed and variable receipts

    @Test func partialReceiptIsStatedAsPartlyReceived() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let source = try monthlySource(context)
        let expected = try event(context, sourceID: source.id, expected: "2026-01-05")

        _ = try receipt(context, eventID: expected.id, amount: "2000.00", date: "2026-01-05")
        let summary = try IncomeManagement.summary(
            forEventID: expected.id,
            today: try date("2026-01-06"),
            in: context
        )
        #expect(summary.state == .partiallyReceived)
        #expect(summary.received(in: "ZAR") == Decimal(2000))
        #expect(summary.receiptCount == 1)
    }

    @Test func receiptMoreThanExpectedIsStatedAsMoreThanExpected() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let source = try monthlySource(context)
        let expected = try event(context, sourceID: source.id, expected: "2026-01-05")

        _ = try receipt(context, eventID: expected.id, amount: "6000.00", date: "2026-01-05")
        let summary = try IncomeManagement.summary(
            forEventID: expected.id,
            today: try date("2026-01-06"),
            in: context
        )
        #expect(summary.state == .overReceived)
    }

    @Test func lateReceiptIsStatedAsLateAndStillCounts() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let source = try monthlySource(context)
        let expected = try event(context, sourceID: source.id, expected: "2026-01-05")

        let late = try receipt(context, eventID: expected.id, amount: "5000.00", date: "2026-01-20")
        #expect(try IncomeManagement.timing(of: late, in: context) == .late)

        let summary = try IncomeManagement.summary(
            forEventID: expected.id,
            today: try date("2026-01-21"),
            in: context
        )
        #expect(summary.state == .received)

        let early = try receipt(context, eventID: expected.id, amount: "1.00", date: "2026-01-02")
        #expect(try IncomeManagement.timing(of: early, in: context) == .early)
        let onTime = try receipt(context, eventID: expected.id, amount: "1.00", date: "2026-01-05")
        #expect(try IncomeManagement.timing(of: onTime, in: context) == .onTime)
    }

    @Test func missedExpectationStaysVisibleAsMissed() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let source = try monthlySource(context)
        let expected = try event(context, sourceID: source.id, expected: "2026-01-05")

        let summary = try IncomeManagement.summary(
            forEventID: expected.id,
            today: try date("2026-02-10"),
            in: context
        )
        #expect(summary.state == .missed)
        #expect(try context.fetch(FetchDescriptor<ExpectedIncomeEventRecord>()).count == 1, "a missed expectation is not deleted")
        #expect(try IncomeManagement.receivedTotals(in: context, period: try period(containing: "2026-01-15")).isEmpty)
    }

    @Test func irregularSourceRecordsWhateverArrived() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let freelance = try IncomeManagement.createSource(
            name: "Freelance",
            expectedAmount: nil,
            frequency: .irregular,
            nextExpectedDate: nil,
            in: context
        )
        let expected = try event(context, sourceID: freelance.id, expected: "2026-01-12")
        #expect(expected.expectedAmount == nil)

        _ = try receipt(context, eventID: expected.id, amount: "1730.45", date: "2026-01-14")
        let summary = try IncomeManagement.summary(
            forEventID: expected.id,
            today: try date("2026-01-15"),
            in: context
        )
        #expect(summary.state == .received)
        #expect(summary.received(in: "ZAR") == Decimal(string: "1730.45"))
    }

    @Test func unlinkedReceiptCountsAsIncomeWithoutAnExpectation() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let january = try period(containing: "2026-01-15")

        _ = try receipt(context, eventID: nil, amount: "900.00", date: "2026-01-08")
        #expect(try IncomeManagement.receivedTotals(in: context, period: january) == ["ZAR": Decimal(900)])
        #expect(try IncomeManagement.expectedTotals(in: context, period: january).isEmpty)
    }

    // MARK: AC-044: period eligibility follows the accounting calendar

    @Test func recordsLandInTheAccountingPeriodOfTheirOwnDate() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let source = try monthlySource(context)

        let firstOfMonth = try event(context, sourceID: source.id, expected: "2026-02-20", accountingDay: 1)
        #expect(firstOfMonth.periodStartISO == "2026-02-01")
        #expect(firstOfMonth.periodEndISO == "2026-02-28")

        let twentyFifth = try event(context, sourceID: source.id, expected: "2026-02-20", accountingDay: 25)
        #expect(twentyFifth.periodStartISO == "2026-01-25")
        #expect(twentyFifth.periodEndISO == "2026-02-24")

        // Redating re-derives the period pair rather than carrying the old one.
        try IncomeManagement.updateEvent(
            id: firstOfMonth.id,
            expectedDate: try date("2026-03-02"),
            amount: try amount("5000.00"),
            note: nil,
            accountingDay: 1,
            in: context
        )
        #expect(firstOfMonth.periodStartISO == "2026-03-01")
        #expect(firstOfMonth.periodEndISO == "2026-03-31")
    }

    @Test func closedPeriodRefusesNewExpectationsAndReceipts() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let source = try monthlySource(context)
        let open = try event(context, sourceID: source.id, expected: "2027-01-20")

        // A period is only eligible for an account when something in it needs accounting for, so
        // the period gets a commitment due inside it before the account is started and completed.
        _ = try onceOffCommitment(context, name: "Annual insurance", due: "2027-01-10")
        let period = try period(containing: "2027-01-15")
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(!entries.isEmpty, "the period must have an entry, or completion proves nothing")
        for entry in entries {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        _ = try AccountHistoryStore.complete(accountID: account.id, in: context, now: t0)

        #expect(throws: IncomeError.completedPeriodRequiresAmendment) {
            _ = try event(context, sourceID: source.id, expected: "2027-01-22")
        }
        #expect(throws: IncomeError.completedPeriodRequiresAmendment) {
            _ = try receipt(context, eventID: open.id, amount: "5000.00", date: "2027-01-21")
        }
        #expect(throws: IncomeError.completedPeriodRequiresAmendment) {
            try IncomeManagement.deleteEvent(id: open.id, in: context)
        }
    }

    // MARK: AC-045: history stays intact

    @Test func changingTheSourceAmountLeavesPastExpectationsIntact() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let source = try monthlySource(context)
        let january = try event(context, sourceID: source.id, expected: "2026-01-05")

        try IncomeManagement.updateSource(
            id: source.id,
            name: "Salary",
            expectedAmount: try amount("6000.00"),
            frequency: .monthly,
            nextExpectedDate: try date("2026-02-05"),
            in: context
        )

        #expect(source.expectedAmountCanonical == "6000")
        #expect(january.expectedAmountCanonical == "5000", "a past expectation keeps the amount it was made with")

        let february = try event(context, sourceID: source.id, expected: "2026-02-05")
        #expect(february.expectedAmountCanonical == "6000")
    }

    @Test func endingASourceKeepsItsEventsAndReceipts() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let source = try monthlySource(context)
        let expected = try event(context, sourceID: source.id, expected: "2026-01-05")
        _ = try receipt(context, eventID: expected.id, amount: "5000.00", date: "2026-01-05")

        try IncomeManagement.endSource(id: source.id, on: try date("2026-01-31"), in: context)

        #expect(source.isEnded)
        #expect(source.endedDateISO == "2026-01-31")
        #expect(try context.fetch(FetchDescriptor<ExpectedIncomeEventRecord>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<TransactionRecord>()).count == 1)
        #expect(throws: IncomeError.sourceEnded) {
            _ = try event(context, sourceID: source.id, expected: "2026-02-05")
        }
    }

    @Test func expectationWithMoneyAgainstItCannotBeDeleted() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let source = try monthlySource(context)
        let expected = try event(context, sourceID: source.id, expected: "2026-01-05")
        _ = try receipt(context, eventID: expected.id, amount: "5000.00", date: "2026-01-05")

        #expect(throws: IncomeError.eventHasReceipts) {
            try IncomeManagement.deleteEvent(id: expected.id, in: context)
        }

        let unused = try event(context, sourceID: source.id, expected: "2026-02-05")
        try IncomeManagement.deleteEvent(id: unused.id, in: context)
        #expect(try context.fetch(FetchDescriptor<ExpectedIncomeEventRecord>()).count == 1)
    }

    // MARK: Validation

    @Test func aSourceNeedsANameAndARepeatingSourceNeedsAnAmount() throws {
        let container = try makeContainer()
        let context = container.mainContext

        #expect(throws: IncomeError.nameRequired) {
            _ = try IncomeManagement.createSource(
                name: "   ",
                expectedAmount: try amount("100.00"),
                frequency: .monthly,
                in: context
            )
        }
        #expect(throws: IncomeError.expectedAmountRequired) {
            _ = try IncomeManagement.createSource(
                name: "Salary",
                expectedAmount: nil,
                frequency: .monthly,
                in: context
            )
        }
        #expect(throws: IncomeError.amountNotPositive) {
            _ = try IncomeManagement.createSource(
                name: "Salary",
                expectedAmount: try amount("0"),
                frequency: .monthly,
                in: context
            )
        }
    }

    @Test func aReceiptMustBeAPositiveAmount() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let source = try monthlySource(context)
        let expected = try event(context, sourceID: source.id, expected: "2026-01-05")

        #expect(throws: IncomeError.amountNotPositive) {
            _ = try IncomeManagement.recordReceipt(
                expectedEventID: expected.id,
                amount: try amount("0"),
                date: try date("2026-01-05"),
                note: nil,
                accountingDay: 1,
                in: context
            )
        }
        #expect(throws: IncomeError.eventNotFound) {
            _ = try IncomeManagement.recordReceipt(
                expectedEventID: UUID(),
                amount: try amount("10.00"),
                date: try date("2026-01-05"),
                note: nil,
                accountingDay: 1,
                in: context
            )
        }
    }

    @Test func receiptDeletionRestoresTheExpectation() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let source = try monthlySource(context)
        let expected = try event(context, sourceID: source.id, expected: "2026-01-05")
        let received = try receipt(context, eventID: expected.id, amount: "5000.00", date: "2026-01-05")

        try IncomeManagement.deleteReceipt(id: received.id, in: context)
        let summary = try IncomeManagement.summary(
            forEventID: expected.id,
            today: try date("2026-01-06"),
            in: context
        )
        #expect(summary.state == .expected)
        #expect(summary.receiptCount == 0)
    }

    // MARK: Migration

    @Test func migrationFromVersionTwoKeepsEveryRecord() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        let categoryID = UUID()
        let financialCategoryID = UUID()

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountSchemaV2.self),
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            context.insert(CategoryRecord(
                id: categoryID,
                kindRawValue: "custom",
                name: "Home",
                createdAt: t0,
                updatedAt: t0
            ))
            context.insert(FinancialCategoryRecord(
                id: financialCategoryID,
                name: "Groceries",
                kindRawValue: FinancialCategoryKind.expense.rawValue,
                sortOrder: 0
            ))
            try context.save()
        }

        // First open at the current version: the income records are added and everything the store
        // already held is untouched.
        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            #expect(try context.fetch(FetchDescriptor<CategoryRecord>()).map(\.name) == ["Home"])
            #expect(try context.fetch(FetchDescriptor<FinancialCategoryRecord>()).map(\.name) == ["Groceries"])
            #expect(try context.fetch(FetchDescriptor<IncomeSourceRecord>()).isEmpty)
            #expect(try context.fetch(FetchDescriptor<ExpectedIncomeEventRecord>()).isEmpty)
            #expect(try context.fetch(FetchDescriptor<TransactionRecord>()).isEmpty)

            let source = try monthlySource(context)
            _ = try event(context, sourceID: source.id, expected: "2026-01-05")
            try context.save()
        }

        // Reopening keeps the migrated records and the income data written after the migration.
        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            #expect(try context.fetch(FetchDescriptor<CategoryRecord>()).map(\.name) == ["Home"])
            #expect(try context.fetch(FetchDescriptor<FinancialCategoryRecord>()).map(\.name) == ["Groceries"])
            #expect(try context.fetch(FetchDescriptor<IncomeSourceRecord>()).map(\.name) == ["Salary"])
            #expect(try context.fetch(FetchDescriptor<ExpectedIncomeEventRecord>()).count == 1)
        }
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("fin03-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    // MARK: An active source's schedule is what the period expects

    /// The case that started this: an active monthly salary whose next date sits inside the period
    /// appeared under Sources and nothing appeared under Expected, because nothing turned a
    /// schedule into an expectation. The period is the one from the report, 2026-11-30 to
    /// 2026-12-30, and the source is his: R49 500,00 monthly, next 2026-12-25.
    @Test func anActiveSourceWhoseNextDateFallsInThePeriodIsExpected() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let salary = try monthlySource(
            context,
            name: "Ack Salary",
            amount: "49500.00",
            nextExpected: "2026-12-25"
        )
        // His accounting day is the 31st, which clamps to 30 November and 31 December, so the
        // period he was looking at runs from 30 November to 30 December.
        let december = try period(containing: "2026-12-15", accountingDay: 31)
        #expect(december.startDate.iso8601 == "2026-11-30")
        #expect(december.endDate.iso8601 == "2026-12-30")

        let created = try IncomeManagement.materialiseExpectations(
            for: december,
            accountingDay: 31,
            in: context
        )

        #expect(created.count == 1)
        #expect(created.first?.sourceID == salary.id)
        #expect(created.first?.expectedDateISO == "2026-12-25")
        #expect(created.first?.expectedAmountCanonical == "49500")
        #expect(try IncomeManagement.expectedTotals(in: context, period: december) == ["ZAR": Decimal(49500)])
        #expect(
            try IncomeManagement.receivedTotals(in: context, period: december).isEmpty,
            "an expectation is not money: nothing has arrived"
        )
    }

    @Test func aPausedSourceProducesNoExpectation() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let paused = try monthlySource(context, name: "Paused", nextExpected: "2026-12-25")
        try IncomeManagement.pauseSource(id: paused.id, in: context)
        let december = try period(containing: "2026-12-15", accountingDay: 30)

        #expect(try IncomeManagement.materialiseExpectations(for: december, accountingDay: 30, in: context).isEmpty)
        #expect(try IncomeManagement.expectedTotals(in: context, period: december).isEmpty)
    }

    @Test func anEndedSourceProducesNoExpectation() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let ended = try monthlySource(context, name: "Ended", nextExpected: "2026-12-25")
        try IncomeManagement.endSource(id: ended.id, on: try date("2026-11-01"), in: context)
        let december = try period(containing: "2026-12-15", accountingDay: 30)

        #expect(try IncomeManagement.materialiseExpectations(for: december, accountingDay: 30, in: context).isEmpty)
    }

    @Test func aSourceWhoseNextDateIsOutsideThePeriodProducesNothing() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try monthlySource(context, name: "January only", nextExpected: "2027-01-05")
        let december = try period(containing: "2026-12-15", accountingDay: 30)

        #expect(try IncomeManagement.materialiseExpectations(for: december, accountingDay: 30, in: context).isEmpty)
        #expect(try IncomeManagement.expectedTotals(in: context, period: december).isEmpty)
    }

    @Test func materialisingTwiceCreatesNothingTwice() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try monthlySource(context, name: "Ack Salary", nextExpected: "2026-12-25")
        let december = try period(containing: "2026-12-15", accountingDay: 30)

        #expect(try IncomeManagement.materialiseExpectations(for: december, accountingDay: 30, in: context).count == 1)
        #expect(try IncomeManagement.materialiseExpectations(for: december, accountingDay: 30, in: context).isEmpty)
        #expect(try IncomeManagement.events(in: context, period: december).count == 1)
    }

    @Test func aWeeklySourceIsExpectedOnceForEachWeekInsideThePeriod() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try IncomeManagement.createSource(
            name: "Weekly share",
            expectedAmount: try amount("500.00"),
            frequency: .weekly,
            nextExpectedDate: try date("2026-12-03"),
            in: context
        )
        let december = try period(containing: "2026-12-15")

        let created = try IncomeManagement.materialiseExpectations(for: december, accountingDay: 1, in: context)

        #expect(
            created.map(\.expectedDateISO).sorted()
                == ["2026-12-03", "2026-12-10", "2026-12-17", "2026-12-24", "2026-12-31"]
        )
    }

    @Test func anIrregularSourceExpectsOnlyTheDateItNames() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try IncomeManagement.createSource(
            name: "Global Link Gift Card",
            expectedAmount: try amount("20.00", "USD"),
            frequency: .irregular,
            nextExpectedDate: try date("2026-12-11"),
            in: context
        )
        let december = try period(containing: "2026-12-15", accountingDay: 30)

        let created = try IncomeManagement.materialiseExpectations(for: december, accountingDay: 30, in: context)

        #expect(created.map(\.expectedDateISO) == ["2026-12-11"])
        #expect(try IncomeManagement.expectedTotals(in: context, period: december) == ["USD": Decimal(20)])
    }

    /// A typed expectation usually has no source, because the form's "From" picker defaults to
    /// "One-off". The schedule must treat that as covering the date, or the period would show both
    /// the typed amount and the source's own and the expected total would double.
    @Test func aHandTypedOnceOffOnTheSameDateCoversIt() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try monthlySource(context, name: "Ack Salary", amount: "49500.00", nextExpected: "2026-12-25")
        let typed = try event(context, expected: "2026-12-25", amount: "49500.00", accountingDay: 30)
        let december = try period(containing: "2026-12-15", accountingDay: 30)

        #expect(typed.sourceID == nil, "the form defaults to One-off, so this is the usual shape")
        #expect(try IncomeManagement.materialiseExpectations(for: december, accountingDay: 30, in: context).isEmpty)
        #expect(try IncomeManagement.events(in: context, period: december).count == 1)
        #expect(try IncomeManagement.expectedTotals(in: context, period: december) == ["ZAR": Decimal(49500)])
    }

    /// The other direction, and the worse one: a typed row for a different amount on the same day is
    /// a different expectation, so the salary's is still created and the period shows both. Matching
    /// on date and currency alone would have hidden R49 500 of expected income behind a R500 gift.
    @Test func aHandTypedOnceOffAtADifferentAmountDoesNotSuppressTheSource() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try monthlySource(context, name: "Ack Salary", amount: "49500.00", nextExpected: "2026-12-25")
        _ = try event(context, expected: "2026-12-25", amount: "500.00", accountingDay: 30)
        let december = try period(containing: "2026-12-15", accountingDay: 30)

        let created = try IncomeManagement.materialiseExpectations(for: december, accountingDay: 30, in: context)

        #expect(created.map(\.expectedAmountCanonical) == ["49500"])
        #expect(try IncomeManagement.events(in: context, period: december).count == 2)
        #expect(try IncomeManagement.expectedTotals(in: context, period: december) == ["ZAR": Decimal(50000)])
    }

    @Test func aFortnightlySourceIsExpectedEveryTwoWeeks() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try IncomeManagement.createSource(
            name: "Fortnightly share",
            expectedAmount: try amount("500.00"),
            frequency: .fortnightly,
            nextExpectedDate: try date("2026-12-03"),
            in: context
        )
        let december = try period(containing: "2026-12-15")

        let created = try IncomeManagement.materialiseExpectations(for: december, accountingDay: 1, in: context)

        #expect(created.map(\.expectedDateISO).sorted() == ["2026-12-03", "2026-12-17", "2026-12-31"])
    }

    /// A monthly source on the 31st is expected on the last day of a short month and then back on the
    /// 31st, not on the 28th for the rest of the year.
    @Test func aMonthlySourceOnTheThirtyFirstClampsIntoShortMonthsWithoutDrifting() throws {
        let quarter = try AccountingPeriod(
            startDate: try date("2026-01-31"),
            endDate: try date("2026-03-31")
        )

        let dates = IncomeSchedule.occurrences(of: try date("2026-01-31"), frequency: .monthly, in: quarter)

        #expect(dates.map(\.iso8601) == ["2026-01-31", "2026-02-28", "2026-03-31"])

        // The leap path is the part a later simplification would break quietly, so it is tested too.
        let leapQuarter = try AccountingPeriod(
            startDate: try date("2028-01-31"),
            endDate: try date("2028-03-31")
        )
        #expect(
            IncomeSchedule.occurrences(of: try date("2028-01-31"), frequency: .monthly, in: leapQuarter)
                .map(\.iso8601) == ["2028-01-31", "2028-02-29", "2028-03-31"]
        )
    }

    @Test func aYearlySourceIsExpectedOnceAndOnlyInsideItsPeriod() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try IncomeManagement.createSource(
            name: "Annual bonus",
            expectedAmount: try amount("12000.00"),
            frequency: .yearly,
            nextExpectedDate: try date("2026-12-25"),
            in: context
        )
        let december = try period(containing: "2026-12-15", accountingDay: 30)

        #expect(
            try IncomeManagement.materialiseExpectations(for: december, accountingDay: 30, in: context)
                .map(\.expectedDateISO) == ["2026-12-25"]
        )

        let january = try period(containing: "2027-01-15", accountingDay: 30)
        #expect(try IncomeManagement.materialiseExpectations(for: january, accountingDay: 30, in: context).isEmpty)
    }

    @Test func aHandEnteredExpectationIsNeverRewritten() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let salary = try monthlySource(context, name: "Ack Salary", amount: "49500.00", nextExpected: "2026-12-25")
        let entered = try event(context, sourceID: salary.id, expected: "2026-12-25", amount: "50000.00", accountingDay: 30)
        let december = try period(containing: "2026-12-15", accountingDay: 30)

        #expect(try IncomeManagement.materialiseExpectations(for: december, accountingDay: 30, in: context).isEmpty)
        #expect(entered.expectedAmountCanonical == "50000")
        #expect(try IncomeManagement.expectedTotals(in: context, period: december) == ["ZAR": Decimal(50000)])
    }

    @Test func aCompletedPeriodGainsNoExpectation() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let salary = try monthlySource(context, name: "Ack Salary", nextExpected: "2026-12-25")
        let december = try period(containing: "2026-12-15", accountingDay: 30)
        // An account needs at least one entry to complete, so the period gets a commitment of its own.
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let starter = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var commitment = CommitmentDraft()
        commitment.name = "Annual insurance"
        commitment.categoryID = starter.id
        commitment.kind = .onceOff
        commitment.onceOffDueDate = december.startDate
        commitment.amountText = ""
        let validated = try #require(CommitmentDraftValidation.validated(commitment))
        _ = try CommitmentManagement.createCommitment(validated, accountingDay: 30, in: context)
        let account = try #require(try MonthlyAccountStore.begin(period: december, in: context))
        for entry in try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context) {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        _ = try AccountHistoryStore.complete(accountID: account.id, in: context, now: t0)

        #expect(try IncomeManagement.materialiseExpectations(for: december, accountingDay: 30, in: context).isEmpty)
        #expect(try IncomeManagement.events(in: context, period: december).isEmpty)
        #expect(salary.isEnded == false)
    }
}
