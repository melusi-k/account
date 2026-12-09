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
}
