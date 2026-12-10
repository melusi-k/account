import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-05 (issue #80): the period's budget and its category allocations, mapped to the issue's six
/// acceptance criteria plus validation and the V3 to V4 migration. The line these tests hold: a
/// planned amount is an intention, never money, and a figure that cannot be worked out is stated as
/// unavailable rather than shown as zero.
@MainActor
struct BudgetTests {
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

    private func seededCategories(_ context: ModelContext) throws {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
    }

    private func category(_ context: ModelContext, _ label: String) throws -> FinancialCategoryRecord {
        try #require(try FinancialCategoryManagement.category(matchingImportedLabel: label, in: context))
    }

    /// One expected income event for the period, which is what an unallocated figure needs.
    @discardableResult
    private func expectedIncome(
        _ context: ModelContext,
        amount value: String = "32000.00",
        on day: String = "2026-01-05",
        currencyCode: String = "ZAR",
        accountingDay: Int = 1
    ) throws -> ExpectedIncomeEventRecord {
        try IncomeManagement.createEvent(
            sourceID: nil,
            expectedDate: try date(day),
            amount: try amount(value, currencyCode),
            note: nil,
            accountingDay: accountingDay,
            in: context
        )
    }

    /// A commitment due inside a period, which makes the period carry a committed obligation.
    @discardableResult
    private func onceOffCommitment(
        _ context: ModelContext,
        name: String,
        due: String,
        amountText: String? = nil
    ) throws -> CommitmentRecord {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let starter = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = starter.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date(due)
        draft.amountText = amountText ?? ""
        draft.currencyCode = amountText == nil ? nil : "ZAR"
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let record = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
        try context.save()
        return record
    }

    // MARK: AC-1: budget periods follow the accounting calendar

    @Test func budgetPeriodsFollowTheConfiguredAccountingDay() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let firstOfMonth = try period(containing: "2026-02-20", accountingDay: 1)
        let budget = try BudgetManagement.openBudget(period: firstOfMonth, in: context)
        #expect(budget.periodStartISO == "2026-02-01")
        #expect(budget.periodEndISO == "2026-02-28")
        #expect(budget.status == .open)

        // The same period returns the same budget: one per period, never a second one.
        let again = try BudgetManagement.openBudget(period: firstOfMonth, in: context)
        #expect(again.id == budget.id)
        #expect(try BudgetManagement.budgets(in: context).count == 1)

        // A period on a different accounting day is a different period, so it gets its own budget.
        let twentyFifth = try period(containing: "2026-02-20", accountingDay: 25)
        #expect(twentyFifth.startDate.iso8601 == "2026-01-25")
        let other = try BudgetManagement.openBudget(period: twentyFifth, in: context)
        #expect(other.id != budget.id)
        #expect(try BudgetManagement.budgets(in: context).count == 2)
        #expect(try BudgetManagement.budget(for: firstOfMonth, in: context)?.id == budget.id)
    }

    // MARK: AC-2: allocations never silently change the currency of the plan

    @Test func anAllocationInAnotherCurrencyIsRefused() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        _ = try expectedIncome(context, amount: "32000.00", currencyCode: "ZAR")
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        let groceries = try category(context, "Groceries")

        #expect(throws: BudgetError.currencyNotInPlan(expected: ["ZAR"], given: "USD")) {
            _ = try BudgetManagement.setAllocation(
                budgetID: budget.id,
                categoryID: groceries.id,
                amount: try amount("4000.00", "USD"),
                in: context
            )
        }
        #expect(try BudgetManagement.allocations(forBudgetID: budget.id, in: context).isEmpty)
    }

    @Test func theFirstAllocationSetsTheCurrencyWhenNoIncomeIsRecorded() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        let groceries = try category(context, "Groceries")
        let transport = try category(context, "Transport")

        _ = try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: groceries.id,
            amount: try amount("4000.00", "ZAR"),
            in: context
        )
        #expect(throws: BudgetError.currencyNotInPlan(expected: ["ZAR"], given: "USD")) {
            _ = try BudgetManagement.setAllocation(
                budgetID: budget.id,
                categoryID: transport.id,
                amount: try amount("1500.00", "USD"),
                in: context
            )
        }
        #expect(try BudgetManagement.allocations(forBudgetID: budget.id, in: context).count == 1)
    }

    @Test func planningMoreThanExpectedIsStatedNotRefused() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        _ = try expectedIncome(context, amount: "1000.00")
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        let groceries = try category(context, "Groceries")

        _ = try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: groceries.id,
            amount: try amount("1500.00"),
            in: context
        )
        let summary = try BudgetManagement.summary(budgetID: budget.id, in: context)
        #expect(summary.unallocated == ["ZAR": Decimal(-500)])
        #expect(summary.isShortfall)
    }

    // MARK: AC-3: unallocated is visible, and never an error or a zero

    @Test func unallocatedIsExpectedIncomeMinusAllocations() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        _ = try expectedIncome(context, amount: "32000.00")
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)

        for (label, value) in [("Groceries", "4000.00"), ("Transport", "1500.00"),
                               ("Eating out", "1200.00"), ("Emergency fund", "2300.00")] {
            let planned = try category(context, label)
            _ = try BudgetManagement.setAllocation(
                budgetID: budget.id,
                categoryID: planned.id,
                amount: try amount(value),
                in: context
            )
        }

        let summary = try BudgetManagement.summary(budgetID: budget.id, in: context)
        #expect(summary.expectedIncome == ["ZAR": Decimal(32000)])
        #expect(summary.allocated == ["ZAR": Decimal(9000)])
        #expect(summary.committedObligations == [:], "no commitment is due in this period")
        #expect(summary.unallocated == ["ZAR": Decimal(23000)])
        #expect(!summary.isShortfall)
    }

    @Test func unallocatedIsUnavailableWithoutExpectedIncomeAndNeverZero() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        let groceries = try category(context, "Groceries")
        _ = try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: groceries.id,
            amount: try amount("9000.00"),
            in: context
        )

        let summary = try BudgetManagement.summary(budgetID: budget.id, in: context)
        #expect(summary.unallocated == nil)
        #expect(summary.unallocated != ["ZAR": Decimal(0)])
        #expect(summary.unallocatedUnavailableReason == "No expected income is recorded for this period.")
        #expect(summary.allocated == ["ZAR": Decimal(9000)])
        #expect(!summary.isShortfall)
    }

    @Test func committedObligationsAppearInThePlanAutomatically() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        _ = try expectedIncome(context, amount: "32000.00")
        _ = try onceOffCommitment(context, name: "Annual insurance", due: "2026-01-10", amountText: "1000.00")
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        let groceries = try category(context, "Groceries")
        _ = try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: groceries.id,
            amount: try amount("4000.00"),
            in: context
        )

        // FIN-06 counts the commitment the user already has: nothing is re-entered as a budget line.
        let summary = try BudgetManagement.summary(budgetID: budget.id, in: context)
        #expect(summary.committedObligations == ["ZAR": Decimal(1000)])
        #expect(summary.committedObligationsUnavailableReason == nil)
        #expect(summary.allocated == ["ZAR": Decimal(4000)])
        #expect(summary.unallocated == ["ZAR": Decimal(27000)], "32,000 - 1,000 - 4,000")
    }

    @Test func aCommitmentWithNoAmountLeavesUnallocatedUnavailable() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        _ = try expectedIncome(context, amount: "32000.00")
        _ = try onceOffCommitment(context, name: "Annual insurance", due: "2026-01-10")
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)

        let summary = try BudgetManagement.summary(budgetID: budget.id, in: context)
        #expect(summary.committedObligations == nil)
        #expect(summary.committedObligationsUnavailableReason?.contains("Annual insurance") == true)
        #expect(summary.unallocated == nil, "unallocated cannot be worked out without the committed figure")
        #expect(summary.unallocatedUnavailableReason != nil)
    }

    // MARK: AC-4: planned amounts are not transactions

    @Test func planningCreatesNoTransactionAndMovesNoMoney() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        _ = try expectedIncome(context, amount: "32000.00")
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        let groceries = try category(context, "Groceries")

        _ = try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: groceries.id,
            amount: try amount("4000.00"),
            in: context
        )

        #expect(try context.fetch(FetchDescriptor<TransactionRecord>()).isEmpty)
        #expect(try IncomeManagement.receivedTotals(in: context, period: january).isEmpty)
        #expect(try IncomeManagement.expectedTotals(in: context, period: january) == ["ZAR": Decimal(32000)])
        #expect(try context.fetch(FetchDescriptor<BudgetAllocationRecord>()).count == 1)
    }

    // MARK: AC-5: open-period edits apply, completed periods do not move

    @Test func anOpenPlanTakesEditsInPlace() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        _ = try expectedIncome(context, amount: "32000.00")
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        let groceries = try category(context, "Groceries")

        let first = try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: groceries.id,
            amount: try amount("4000.00"),
            in: context
        )
        let edited = try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: groceries.id,
            amount: try amount("4500.00"),
            note: "  mid-period change  ",
            in: context
        )
        #expect(edited.id == first.id, "an open-period edit updates the plan in place")
        #expect(try BudgetManagement.allocations(forBudgetID: budget.id, in: context).count == 1)
        #expect(edited.amountCanonical == "4500")
        #expect(edited.note == "mid-period change")
        let summary = try BudgetManagement.summary(budgetID: budget.id, in: context)
        #expect(summary.allocated == ["ZAR": Decimal(4500)])
    }

    @Test func aCompletedBudgetRefusesEveryEdit() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        _ = try expectedIncome(context, amount: "32000.00")
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        let groceries = try category(context, "Groceries")
        let allocation = try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: groceries.id,
            amount: try amount("4000.00"),
            in: context
        )

        try BudgetManagement.markCompleted(id: budget.id, completedAt: t0, in: context)
        #expect(budget.isCompleted)
        #expect(budget.completedAt == t0)

        #expect(throws: BudgetError.completedBudgetIsImmutable) {
            _ = try BudgetManagement.setAllocation(
                budgetID: budget.id,
                categoryID: groceries.id,
                amount: try amount("5000.00"),
                in: context
            )
        }
        #expect(throws: BudgetError.completedBudgetIsImmutable) {
            try BudgetManagement.removeAllocation(id: allocation.id, in: context)
        }
        #expect(throws: BudgetError.completedBudgetIsImmutable) {
            try BudgetManagement.deleteBudget(id: budget.id, in: context)
        }
        #expect(try BudgetManagement.allocations(forBudgetID: budget.id, in: context).count == 1)
    }

    /// Completes the period's monthly account, which is what makes the period history.
    private func completeAccount(for period: AccountingPeriod, in context: ModelContext) throws {
        _ = try onceOffCommitment(context, name: "Annual insurance", due: period.startDate.iso8601)
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(!entries.isEmpty, "the period must have an entry, or completion proves nothing")
        for entry in entries {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        _ = try AccountHistoryStore.complete(accountID: account.id, in: context, now: t0)
    }

    @Test func aClosedPeriodRefusesAPlanChange() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        _ = try expectedIncome(context, amount: "32000.00", on: "2027-01-05")
        let period = try period(containing: "2027-01-15")
        let budget = try BudgetManagement.openBudget(period: period, in: context)
        let groceries = try category(context, "Groceries")
        let allocation = try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: groceries.id,
            amount: try amount("4000.00"),
            in: context
        )

        try completeAccount(for: period, in: context)

        #expect(throws: BudgetError.completedPeriodRequiresAmendment) {
            _ = try BudgetManagement.setAllocation(
                budgetID: budget.id,
                categoryID: groceries.id,
                amount: try amount("5000.00"),
                in: context
            )
        }
        #expect(throws: BudgetError.completedPeriodRequiresAmendment) {
            try BudgetManagement.removeAllocation(id: allocation.id, in: context)
        }
        #expect(throws: BudgetError.completedPeriodRequiresAmendment) {
            try BudgetManagement.deleteBudget(id: budget.id, in: context)
        }
        #expect(allocation.amountCanonical == "4000", "a closed period keeps the plan it was completed with")
    }

    @Test func aClosedPeriodCannotStartAPlan() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        let period = try period(containing: "2027-01-15")
        try completeAccount(for: period, in: context)

        #expect(throws: BudgetError.completedPeriodRequiresAmendment) {
            _ = try BudgetManagement.openBudget(period: period, in: context)
        }
        #expect(try BudgetManagement.budgets(in: context).isEmpty)
    }

    // MARK: AC-6: the figures reconcile to their source records

    @Test func theSummaryReconcilesToTheStoredRecords() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        _ = try expectedIncome(context, amount: "18000.00")
        _ = try expectedIncome(context, amount: "14000.00", on: "2026-01-20")
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)

        for (label, value) in [("Groceries", "4000.00"), ("Transport", "1500.00"), ("Eating out", "1200.00")] {
            let planned = try category(context, label)
            _ = try BudgetManagement.setAllocation(
                budgetID: budget.id,
                categoryID: planned.id,
                amount: try amount(value),
                in: context
            )
        }

        // Recomputed from the records themselves, independently of the summary.
        let events = try context.fetch(FetchDescriptor<ExpectedIncomeEventRecord>())
        let expectedFromRecords = events.reduce(Decimal(0)) { total, event in
            total + (event.expectedAmount?.decimalValue ?? 0)
        }
        let allocations = try context.fetch(FetchDescriptor<BudgetAllocationRecord>())
        let allocatedFromRecords = allocations.reduce(Decimal(0)) { total, allocation in
            total + (allocation.amount?.decimalValue ?? 0)
        }

        let summary = try BudgetManagement.summary(budgetID: budget.id, in: context)
        #expect(expectedFromRecords == Decimal(32000))
        #expect(allocatedFromRecords == Decimal(6700))
        #expect(summary.expectedIncome["ZAR"] == expectedFromRecords)
        #expect(summary.allocated["ZAR"] == allocatedFromRecords)
        #expect(summary.unallocated?["ZAR"] == expectedFromRecords - allocatedFromRecords)
    }

    // MARK: Validation and lifecycle

    @Test func anAllocationNeedsAPositiveAmountAndAUsableCategory() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        let groceries = try category(context, "Groceries")

        #expect(throws: BudgetError.amountNotPositive) {
            _ = try BudgetManagement.setAllocation(
                budgetID: budget.id,
                categoryID: groceries.id,
                amount: try amount("0"),
                in: context
            )
        }
        #expect(throws: BudgetError.categoryNotFound) {
            _ = try BudgetManagement.setAllocation(
                budgetID: budget.id,
                categoryID: UUID(),
                amount: try amount("100.00"),
                in: context
            )
        }

        let groceriesID = groceries.id
        try FinancialCategoryManagement.archive(id: groceriesID, in: context)
        #expect(throws: FinancialCategoryError.categoryArchived) {
            _ = try BudgetManagement.setAllocation(
                budgetID: budget.id,
                categoryID: groceriesID,
                amount: try amount("100.00"),
                in: context
            )
        }
    }

    @Test func aCategoryWithAPlanIsReferencedAndCannotBeDeleted() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        let custom = try FinancialCategoryManagement.create(
            kind: .expense,
            name: "School fees",
            in: context
        )
        _ = try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: custom.id,
            amount: try amount("2500.00"),
            in: context
        )

        let usage = try FinancialCategoryUsage.current(for: custom.id, in: context)
        #expect(usage.budgetLineCount == 1)
        #expect(usage.isReferenced)
        #expect(throws: FinancialCategoryError.categoryInUse) {
            try FinancialCategoryManagement.delete(id: custom.id, in: context, usage: usage)
        }
    }

    @Test func removingAPlannedAmountLeavesTheCategoryUnplanned() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        _ = try expectedIncome(context, amount: "32000.00")
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        let groceries = try category(context, "Groceries")
        let allocation = try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: groceries.id,
            amount: try amount("4000.00"),
            in: context
        )

        try BudgetManagement.removeAllocation(id: allocation.id, in: context)
        #expect(try BudgetManagement.allocations(forBudgetID: budget.id, in: context).isEmpty)
        #expect(try BudgetManagement.allocation(budgetID: budget.id, categoryID: groceries.id, in: context) == nil)
        let summary = try BudgetManagement.summary(budgetID: budget.id, in: context)
        #expect(summary.allocated.isEmpty)
        #expect(summary.unallocated == ["ZAR": Decimal(32000)])
    }

    @Test func deletingAnOpenBudgetRemovesItsAllocations() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seededCategories(context)
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        let groceries = try category(context, "Groceries")
        _ = try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: groceries.id,
            amount: try amount("4000.00"),
            in: context
        )

        try BudgetManagement.deleteBudget(id: budget.id, in: context)
        #expect(try BudgetManagement.budgets(in: context).isEmpty)
        #expect(try context.fetch(FetchDescriptor<BudgetAllocationRecord>()).isEmpty)
    }

    // MARK: Migration

    @Test func migrationFromVersionThreeKeepsEveryRecord() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        let sourceID = UUID()

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountSchemaV3.self),
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            context.insert(IncomeSourceRecord(
                id: sourceID,
                name: "Salary",
                expectedAmountCanonical: "32000",
                expectedCurrencyCode: "ZAR",
                frequencyRawValue: IncomeFrequency.monthly.rawValue,
                nextExpectedDateISO: "2026-02-05",
                createdAt: t0,
                updatedAt: t0
            ))
            context.insert(FinancialCategoryRecord(
                id: UUID(),
                name: "Groceries",
                kindRawValue: FinancialCategoryKind.expense.rawValue,
                sortOrder: 0
            ))
            try context.save()
        }

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            #expect(try context.fetch(FetchDescriptor<IncomeSourceRecord>()).map(\.name) == ["Salary"])
            #expect(try context.fetch(FetchDescriptor<FinancialCategoryRecord>()).map(\.name) == ["Groceries"])
            #expect(try context.fetch(FetchDescriptor<BudgetRecord>()).isEmpty)
            #expect(try context.fetch(FetchDescriptor<BudgetAllocationRecord>()).isEmpty)

            let january = try period(containing: "2026-01-15")
            let budget = try BudgetManagement.openBudget(period: january, in: context)
            let groceries = try category(context, "Groceries")
            _ = try BudgetManagement.setAllocation(
                budgetID: budget.id,
                categoryID: groceries.id,
                amount: try amount("4000.00"),
                in: context
            )
            try context.save()
        }

        // Reopening keeps the migrated records and the plan written after the migration.
        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            #expect(try context.fetch(FetchDescriptor<IncomeSourceRecord>()).map(\.name) == ["Salary"])
            #expect(try context.fetch(FetchDescriptor<BudgetRecord>()).count == 1)
            #expect(try context.fetch(FetchDescriptor<BudgetAllocationRecord>()).count == 1)
        }
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("fin05-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
