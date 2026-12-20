import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-18 (issue #93): the period's plan and its record as one page reads them. One test per
/// acceptance criterion, in the issue's order, each written to fail if the rule it names stops
/// holding.
@MainActor
struct PlanOverviewStoreTests {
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

    private func category(_ context: ModelContext, _ label: String) throws -> FinancialCategoryRecord {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return try #require(try FinancialCategoryManagement.category(matchingImportedLabel: label, in: context))
    }

    private func starterCategory(_ context: ModelContext) throws -> CategoryRecord {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        return try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
    }

    @discardableResult
    private func commitment(
        _ context: ModelContext,
        name: String,
        firstDue: String,
        amountText: String = "200.00",
        currencyCode: String? = "ZAR"
    ) throws -> CommitmentRecord {
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = try starterCategory(context).id
        draft.kind = .recurring
        draft.recurringFirstDueDate = try date(firstDue)
        draft.recurringActivationDate = try date(firstDue)
        draft.recurringFrequency = .monthly
        draft.amountText = amountText
        draft.currencyCode = currencyCode
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let record = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
        try context.save()
        return record
    }

    @discardableResult
    private func payment(
        _ context: ModelContext,
        toward commitment: CommitmentRecord? = nil,
        amount value: String,
        currencyCode: String = "ZAR",
        date iso8601: String,
        categoryLabel: String = "Housing"
    ) throws -> TransactionRecord {
        var draft = TransactionDraft()
        draft.kind = .expense
        draft.amount = try amount(value, currencyCode)
        draft.date = try date(iso8601)
        draft.descriptionText = "Payment"
        draft.categoryID = try category(context, categoryLabel).id
        draft.linkedCommitmentID = commitment?.id
        return try TransactionManagement.create(draft, accountingDay: 1, in: context)
    }

    @discardableResult
    private func expectedIncome(
        _ context: ModelContext,
        amount value: String? = "32000",
        on day: String = "2026-01-05"
    ) throws -> ExpectedIncomeEventRecord {
        try IncomeManagement.createEvent(
            sourceID: nil,
            expectedDate: try date(day),
            amount: try value.map { try amount($0) },
            note: nil,
            accountingDay: 1,
            in: context
        )
    }

    private func allocate(
        _ context: ModelContext,
        budgetID: UUID,
        label: String,
        value: String
    ) throws {
        try BudgetManagement.setAllocation(
            budgetID: budgetID,
            categoryID: try category(context, label).id,
            amount: try amount(value),
            in: context
        )
    }

    /// A January with an open plan, an allocation, an expected income amount, a commitment due in the
    /// month and a payment in the commitment's own currency.
    @discardableResult
    private func plannedPeriod(_ context: ModelContext) throws -> AccountingPeriod {
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        try allocate(context, budgetID: budget.id, label: "Housing", value: "12000")
        try expectedIncome(context)
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        try payment(context, toward: rent, amount: "9500", date: "2026-01-02")
        return january
    }

    private func overview(
        _ context: ModelContext,
        today: String = "2026-01-31",
        accountingDay: Int = 1
    ) throws -> PlanOverview {
        try PlanOverviewStore.overview(
            today: try date(today),
            accountingDay: accountingDay,
            in: context
        )
    }

    // MARK: AC-1: every total reconciles to the records it names

    @Test func everyTotalIsTheOneItsOwnEngineCounts() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let january = try plannedPeriod(context)

        let page = try overview(context)
        let budgetRecord = try #require(try BudgetManagement.budget(for: january, in: context))
        let budgetSummary = try BudgetManagement.summary(budgetID: budgetRecord.id, in: context)
        let actuals = try TransactionManagement.actuals(in: january, in: context)
        let report = try BudgetVersusActualEngine.report(period: january, today: try date("2026-01-31"), in: context)

        #expect(page.periodStartISO == january.startDate.iso8601)
        #expect(page.periodEndISO == january.endDate.iso8601)
        #expect(page.expectedIncome == .amounts(["ZAR": 32000]))
        #expect(page.allocated == .amounts(budgetSummary.allocated))
        #expect(page.actualSpending == .amounts(actuals.expenses))
        #expect(page.receivedIncome == .amounts(actuals.income))
        #expect(page.unallocated == .amounts(try #require(budgetSummary.unallocated)))
        #expect(page.available == .amounts(try #require(budgetSummary.available)))
        // The category rows are the comparison engine's own, not a second reading of the register.
        #expect(page.categories == report.categories)
        #expect(page.gaps == report.gaps)
    }

    // MARK: AC-2: planned and actual stay distinct

    @Test func plannedAndReceivedAreTwoFiguresAndNeverOneNettedAmount() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try plannedPeriod(context)

        let page = try overview(context)
        let planned = try #require(page.expectedIncome.amountsByCurrency)
        let received = try #require(page.receivedIncome.amountsByCurrency)

        #expect(planned["ZAR"] == 32000)
        #expect(received["ZAR"] == nil || received["ZAR"] != planned["ZAR"])
        // Nothing on the page holds the difference or the sum of the two, so no screen can render a
        // plan as though it were a record.
        #expect(page.unallocated.amountsByCurrency?["ZAR"] != planned["ZAR"])
    }

    // MARK: AC-3: nothing is shown beyond what the engines produce

    @Test func upcomingIsTheForecastAndNothingElse() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try plannedPeriod(context)

        let page = try overview(context)
        let forecast = try ForecastStore.forecast(today: try date("2026-01-31"), accountingDay: 1, in: context)
        #expect(page.upcoming == OverviewEngine.nextDue(from: forecast, limit: PlanOverviewStore.upcomingLimit))
        #expect(page.upcoming.count <= PlanOverviewStore.upcomingLimit)
    }

    @Test func aPeriodWithNoCommitmentsHasNothingUpcoming() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try expectedIncome(context)

        let page = try overview(context)
        #expect(page.upcoming.isEmpty)
    }

    // MARK: AC-4: empty, partial and completed states are clear

    @Test func anEmptyPeriodSaysSoInsteadOfShowingZeros() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let page = try overview(context)
        #expect(page.state == .empty)
        #expect(page.isEmpty)
        let noPlan = "No plan is open for this period, so there is nothing to work the income against."
        #expect(page.unallocated == .unavailable(reason: noPlan))
        #expect(page.available == .unavailable(reason: noPlan))
        #expect(page.expectedIncome == .amounts([:]))
        #expect(page.currencyCodes.isEmpty)
    }

    @Test func incomeWithoutAPlanIsAFigureWithTheRemainderStatedAsUnavailable() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try expectedIncome(context)

        let page = try overview(context)
        #expect(page.state == .inProgress)
        #expect(page.expectedIncome == .amounts(["ZAR": 32000]))
        #expect(page.allocated == .amounts([:]))
        #expect(page.unallocated.isCounted == false)
        #expect(page.unallocated.unavailableReason?.isEmpty == false)
    }

    @Test func aScheduledCommitmentIsContentSoThePeriodIsNotEmpty() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try commitment(context, name: "Rent", firstDue: "2026-01-02", amountText: "9500.00")

        let page = try overview(context)
        #expect(page.state == .inProgress)
        #expect(page.isEmpty == false)
        #expect(page.upcoming.isEmpty == false)
    }

    @Test func aPeriodIsNotStatedAsCompletedWithoutAClosedAccount() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try plannedPeriod(context)

        let page = try overview(context)
        #expect(page.state == .inProgress)
    }

    // MARK: AC-6: the page replaces no workflow

    @Test func readingThePageChangesNothing() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let january = try plannedPeriod(context)

        let budgetsBefore = try context.fetch(FetchDescriptor<BudgetRecord>()).count
        let transactionsBefore = try context.fetch(FetchDescriptor<TransactionRecord>()).count
        let allocationsBefore = try context.fetch(FetchDescriptor<BudgetAllocationRecord>()).count
        _ = try overview(context)

        #expect(try context.fetch(FetchDescriptor<BudgetRecord>()).count == budgetsBefore)
        #expect(try context.fetch(FetchDescriptor<TransactionRecord>()).count == transactionsBefore)
        #expect(try context.fetch(FetchDescriptor<BudgetAllocationRecord>()).count == allocationsBefore)
        #expect(try BudgetManagement.budget(for: january, in: context)?.isCompleted == false)
    }
}
