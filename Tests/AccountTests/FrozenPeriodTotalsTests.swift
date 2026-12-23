import Foundation
import SwiftData
import Testing
@testable import Account

/// #89 (FIN-14 slice 2): the totals a completed period is closed with. Every test here checks the
/// figure against the records it was summed from, and the count against the rows it was counted over,
/// because a total that drifts from its records is worse than one that is absent.
@MainActor
struct FrozenPeriodTotalsTests {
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

    private func period(containing iso8601: String) throws -> AccountingPeriod {
        try AccountingCalendarEngine.period(containing: try date(iso8601), accountingDay: 1)
    }

    private func category(_ context: ModelContext, _ label: String) throws -> FinancialCategoryRecord {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return try #require(try FinancialCategoryManagement.category(matchingImportedLabel: label, in: context))
    }

    @discardableResult
    private func income(_ context: ModelContext, _ value: String, on day: String) throws -> TransactionRecord {
        var draft = TransactionDraft()
        draft.kind = .income
        draft.amount = try amount(value)
        draft.date = try date(day)
        draft.descriptionText = "Salary"
        return try TransactionManagement.create(draft, accountingDay: 1, in: context)
    }

    @discardableResult
    private func expense(
        _ context: ModelContext,
        _ value: String,
        on day: String,
        categoryLabel: String = "Housing"
    ) throws -> TransactionRecord {
        var draft = TransactionDraft()
        draft.kind = .expense
        draft.amount = try amount(value)
        draft.date = try date(day)
        draft.descriptionText = "Rent"
        draft.categoryID = try category(context, categoryLabel).id
        return try TransactionManagement.create(draft, accountingDay: 1, in: context)
    }

    @discardableResult
    private func refund(_ context: ModelContext, of row: TransactionRecord, _ value: String, on day: String) throws -> TransactionRecord {
        var draft = TransactionDraft()
        draft.kind = .refund
        draft.amount = try amount(value)
        draft.date = try date(day)
        draft.descriptionText = "Refund"
        draft.categoryID = row.categoryID
        draft.refundedTransactionID = row.id
        return try TransactionManagement.create(draft, accountingDay: 1, in: context)
    }

    private func budget(_ context: ModelContext, _ period: AccountingPeriod, allocating value: String) throws -> BudgetRecord {
        let budget = try BudgetManagement.openBudget(period: period, in: context)
        try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: try category(context, "Housing").id,
            amount: try amount(value),
            in: context
        )
        return budget
    }

    private func totals(_ context: ModelContext, _ period: AccountingPeriod) throws -> FrozenPeriodTotalsV1 {
        try FrozenPeriodTotalsBuilder.totals(period: period, primaryCurrency: "ZAR", in: context)
    }

    // MARK: The figures and the counts they rest on

    @Test("A period's totals carry the income, expense and allocation figures, each with the count it was summed from")
    func totalsCarryTheirCounts() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let january = try period(containing: "2026-01-15")
        try budget(context, january, allocating: "12000")
        try income(context, "32000", on: "2026-01-05")
        let rent = try expense(context, "9500", on: "2026-01-02")
        try refund(context, of: rent, "500", on: "2026-01-10")

        let frozen = try totals(context, january)

        let incomeRow = try #require(frozen.row(.income, currencyCode: "ZAR"))
        #expect(incomeRow.amountCanonical == "32000")
        #expect(incomeRow.recordCount == 1)

        // Net of the refund, and the refund is one of the two rows the net figure rests on.
        let expenseRow = try #require(frozen.row(.expense, currencyCode: "ZAR"))
        #expect(expenseRow.amountCanonical == "9000")
        #expect(expenseRow.recordCount == 2)

        let allocationRow = try #require(frozen.row(.allocation, currencyCode: "ZAR"))
        #expect(allocationRow.amountCanonical == "12000")
        #expect(allocationRow.recordCount == 1)

        #expect(frozen.periodStartISO == january.startDate.iso8601)
        #expect(frozen.periodEndISO == january.endDate.iso8601)
    }

    @Test("A period with no receipts states income as zero from no records, which is not the same as saying nothing")
    func emptyIncomeIsAZeroWithNoRecords() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let january = try period(containing: "2026-01-15")
        try budget(context, january, allocating: "12000")

        let frozen = try totals(context, january)

        let incomeRow = try #require(frozen.row(.income, currencyCode: "ZAR"))
        #expect(incomeRow.amountCanonical == "0")
        #expect(incomeRow.recordCount == 0)
        let expenseRow = try #require(frozen.row(.expense, currencyCode: "ZAR"))
        #expect(expenseRow.amountCanonical == "0")
        #expect(expenseRow.recordCount == 0)
    }

    @Test("An income row the reader cannot read removes the income total rather than shrinking it in silence")
    func unreadableIncomeRemovesTheTotal() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let january = try period(containing: "2026-01-15")
        try budget(context, january, allocating: "12000")
        try income(context, "32000", on: "2026-01-05")
        try expense(context, "9500", on: "2026-01-02")

        // A receipt whose amount string does not parse: money the register holds and a total would not.
        context.insert(TransactionRecord(
            kindRawValue: TransactionKind.income.rawValue,
            amountCanonical: "not-a-number",
            currencyCode: "ZAR",
            dateISO: "2026-01-09",
            periodStartISO: january.startDate.iso8601,
            periodEndISO: january.endDate.iso8601
        ))
        try context.save()

        let frozen = try totals(context, january)

        #expect(frozen.row(.income, currencyCode: "ZAR") == nil)
        // The spending side was readable and is still stated.
        #expect(try #require(frozen.row(.expense, currencyCode: "ZAR")).amountCanonical == "9500")
    }

    @Test("An allocation row the reader cannot read removes the allocation total rather than shrinking it in silence")
    func unreadableAllocationRemovesTheTotal() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let january = try period(containing: "2026-01-15")
        let opened = try budget(context, january, allocating: "12000")
        context.insert(BudgetAllocationRecord(
            budgetID: opened.id,
            categoryID: try category(context, "Transport").id,
            amountCanonical: "not-a-number",
            currencyCode: "ZAR"
        ))
        try context.save()

        let frozen = try totals(context, january)

        #expect(frozen.row(.allocation, currencyCode: "ZAR") == nil)
    }

    @Test("Two currencies are two rows, and no figure is ever converted into the other")
    func currenciesStayApart() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let january = try period(containing: "2026-01-15")
        try budget(context, january, allocating: "12000")
        try income(context, "32000", on: "2026-01-05")
        var draft = TransactionDraft()
        draft.kind = .income
        draft.amount = try amount("500", "USD")
        draft.date = try date("2026-01-08")
        draft.descriptionText = "Consulting"
        try TransactionManagement.create(draft, accountingDay: 1, in: context)

        let frozen = try totals(context, january)

        #expect(try #require(frozen.row(.income, currencyCode: "ZAR")).amountCanonical == "32000")
        #expect(try #require(frozen.row(.income, currencyCode: "USD")).amountCanonical == "500")
        #expect(frozen.currencyCodes == ["USD", "ZAR"])
    }

    // MARK: The stored payload

    @Test("The payload round-trips through its canonical JSON, and refuses a format version it does not know")
    func payloadRoundTrips() throws {
        let frozen = FrozenPeriodTotalsV1(
            periodStartISO: "2026-01-01",
            periodEndISO: "2026-01-31",
            rows: [
                .init(kind: .income, currencyCode: "ZAR", amountCanonical: "32000", recordCount: 1),
                .init(kind: .expense, currencyCode: "ZAR", amountCanonical: "9000", recordCount: 2)
            ]
        )

        let json = try frozen.canonicalJSON()
        #expect(try FrozenPeriodTotalsV1.decode(json) == frozen)
        #expect(json.contains("\"formatVersion\":1"))

        let future = json.replacingOccurrences(of: "\"formatVersion\":1", with: "\"formatVersion\":2")
        #expect(throws: FrozenPeriodTotalsError.unknownFormatVersion(2)) {
            try FrozenPeriodTotalsV1.decode(future)
        }
    }

    @Test("A completed snapshot carries its totals into the archive and back out again")
    func archiveCarriesTheTotals() throws {
        let frozen = FrozenPeriodTotalsV1(
            periodStartISO: "2026-01-01",
            periodEndISO: "2026-01-31",
            rows: [.init(kind: .income, currencyCode: "ZAR", amountCanonical: "32000", recordCount: 1)]
        )
        let json = try frozen.canonicalJSON()

        let record = CompletedAccountSnapshotRecord(
            periodStartDateISO: "2026-01-01",
            periodEndDateISO: "2026-01-31",
            versionNumber: 1,
            sourceWorkingAccountID: UUID(),
            frozenTotalsCanonicalJSON: json
        )

        let archived = ArchiveCompletedSnapshot(record)
        #expect(archived.frozenTotalsCanonicalJSON == json)

        let restored = archived.makeRecord()
        #expect(restored.frozenTotalsCanonicalJSON == json)

        #expect(ArchiveCodec.currentFormatVersion == 11)
    }

    // MARK: Reading it back on the screen

    @Test("A period completed before totals were frozen says they are not recorded, never zero")
    func olderPeriodsSayNotRecorded() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let snapshot = CompletedAccountSnapshotRecord(
            periodStartDateISO: "2026-01-01",
            periodEndDateISO: "2026-01-31",
            versionNumber: 1,
            completedAt: Date(timeIntervalSince1970: 1_800_000_000),
            sourceWorkingAccountID: UUID()
        )
        context.insert(snapshot)
        try context.save()

        let summary = HistoricalSummaryEngine.summarise(snapshot: snapshot, records: [])
        let screen = HistoricalSummaryPresentation.make(from: HistoricalSummary(periods: [summary])) { value, code in
            "\(code) \(value)"
        }
        let lines = screen.periods[0].totalsLines.joined(separator: " ").lowercased()

        #expect(lines.contains("not recorded"))
        #expect(lines.contains("live register"))
    }

    @Test("A frozen period states each figure with the count it rests on")
    func frozenPeriodsStateTheirFigures() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let frozen = FrozenPeriodTotalsV1(
            periodStartISO: "2026-01-01",
            periodEndISO: "2026-01-31",
            rows: [
                .init(kind: .income, currencyCode: "ZAR", amountCanonical: "32000", recordCount: 1),
                .init(kind: .expense, currencyCode: "ZAR", amountCanonical: "9000", recordCount: 2),
                .init(kind: .allocation, currencyCode: "ZAR", amountCanonical: "12000", recordCount: 1)
            ]
        )
        let snapshot = CompletedAccountSnapshotRecord(
            periodStartDateISO: "2026-01-01",
            periodEndDateISO: "2026-01-31",
            versionNumber: 1,
            completedAt: Date(timeIntervalSince1970: 1_800_000_000),
            sourceWorkingAccountID: UUID(),
            frozenTotalsCanonicalJSON: try frozen.canonicalJSON()
        )
        context.insert(snapshot)
        try context.save()

        let summary = HistoricalSummaryEngine.summarise(snapshot: snapshot, records: [])
        let screen = HistoricalSummaryPresentation.make(from: HistoricalSummary(periods: [summary])) { value, code in
            "\(code) \(value)"
        }
        let lines = screen.periods[0].totalsLines

        #expect(lines.count == 3)
        #expect(lines[0] == "Income in ZAR: ZAR 32000, from 1 record")
        #expect(lines[1] == "Expense in ZAR: ZAR 9000, from 2 records")
        #expect(lines[2] == "Allocated in ZAR: ZAR 12000, from 1 record")
    }
}
