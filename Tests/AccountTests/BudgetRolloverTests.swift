import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-12 (issue #87): rollover. One test per acceptance criterion, plus the boundary and sign cases
/// the issue names, each written to fail if the rule it states stops holding.
@MainActor
struct BudgetRolloverTests {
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

    private func line(
        categoryID: UUID = UUID(),
        name: String,
        currencyCode: String = "ZAR",
        planned: String?,
        actual: String
    ) throws -> CategoryPlanVersusActual {
        let plannedValue = planned.flatMap { Decimal(string: $0) }
        let actualValue = Decimal(string: actual) ?? 0
        let remaining = plannedValue.map { $0 - actualValue }
        let overPlan = plannedValue.flatMap { actualValue > $0 ? actualValue - $0 : nil }
        return CategoryPlanVersusActual(
            categoryID: categoryID,
            name: name,
            currencyCode: currencyCode,
            planned: plannedValue,
            actual: actualValue,
            hasRecordedMovements: actualValue != 0,
            remaining: remaining,
            overPlan: overPlan,
            state: plannedValue == nil
                ? .recordedWithoutPlan
                : (actualValue == 0 ? .plannedWithoutRecord : .plannedAndRecorded)
        )
    }

    /// A report for one period, with every figure this suite does not vary held at "nothing to say".
    private func report(
        for period: AccountingPeriod,
        isBudgetCompleted: Bool = true,
        categories: [CategoryPlanVersusActual]
    ) -> BudgetVersusActual {
        BudgetVersusActual(
            periodStartISO: period.startDate.iso8601,
            periodEndISO: period.endDate.iso8601,
            hasBudget: true,
            isBudgetCompleted: isBudgetCompleted,
            plannedIncome: [:],
            plannedIncomeIsComplete: true,
            receivedIncome: [:],
            receivedIncomeIsComplete: true,
            incomeDifference: [:],
            committedObligations: [:],
            paidAgainstCommitments: [:],
            paidAgainstCommitmentsIsComplete: true,
            outstandingCommitments: [:],
            outstandingCommitmentsIsComplete: true,
            categories: categories,
            gaps: []
        )
    }

    // MARK: Reset is the default

    /// AC: "Rollover behaviour is explicit and configurable" and "No amount carries forward without
    /// a visible rule/event". With no decision recorded, nothing crosses, and every line says why.
    @Test func theDefaultRuleCarriesNothing() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let housing = try line(name: "Housing", planned: "12000", actual: "9500")
        let plan = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [housing]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1
        )

        #expect(plan.carriesNothing)
        #expect(plan.carries.isEmpty)
        let skip = try #require(plan.skips.first)
        #expect(skip.reason == .resetRule)
        #expect(skip.categoryID == housing.categoryID)
    }

    // MARK: Both signs

    /// AC: "Positive and negative balances are tested." Money planned and not spent carries as a
    /// positive amount.
    @Test func aPositiveClosingBalanceCarries() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let housing = try line(name: "Housing", planned: "12000", actual: "9500")
        let plan = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [housing]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )

        let carry = try #require(plan.carries.first)
        #expect(carry.amount == 2500)
        #expect(carry.currencyCode == "ZAR")
        #expect(carry.categoryID == housing.categoryID)
        #expect(plan.skips.isEmpty)
    }

    /// AC: "Positive and negative balances are tested." Spending beyond the plan carries as a
    /// negative amount: it is a fact about the period, not an error and not a zero.
    @Test func aNegativeClosingBalanceCarries() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let groceries = try line(name: "Groceries", planned: "4000", actual: "4620.50")
        let plan = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [groceries]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )

        let carry = try #require(plan.carries.first)
        #expect(carry.amount == (Decimal(string: "-620.5") ?? 0))
    }

    /// A line that landed exactly on its plan carries nothing: a zero event would claim a rollover
    /// happened when no money moved.
    @Test func anExactMatchCarriesNothing() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let housing = try line(name: "Housing", planned: "12000", actual: "12000")
        let plan = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [housing]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )

        #expect(plan.carries.isEmpty)
        let skip = try #require(plan.skips.first)
        #expect(skip.reason == .zeroBalance)
    }

    // MARK: Per-category choice

    /// AC: "Rollover behaviour is explicit and configurable." A per-category decision beats the
    /// default in both directions: carrying chosen over a reset default, and reset chosen over a
    /// carry default.
    @Test func perCategoryChoicesOverrideTheDefaultBothWays() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let housing = try line(name: "Housing", planned: "12000", actual: "9500")
        let travel = try line(name: "Travel", planned: "3000", actual: "1200")

        let overResetDefault = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [housing, travel]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .reset,
            rules: [housing.categoryID: .carry]
        )
        #expect(overResetDefault.carries.map(\.categoryID) == [housing.categoryID])
        #expect(overResetDefault.skips.map(\.categoryID) == [travel.categoryID])
        #expect(overResetDefault.skips.first?.reason == .resetRule)

        let overCarryDefault = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [housing, travel]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry,
            rules: [travel.categoryID: .reset]
        )
        #expect(overCarryDefault.carries.map(\.categoryID) == [housing.categoryID])
        #expect(overCarryDefault.skips.map(\.categoryID) == [travel.categoryID])
        #expect(overCarryDefault.skips.first?.reason == .resetRule)
    }

    // MARK: No plan, no balance

    /// A category with recorded spending and no allocation has no balance to compare against. It is
    /// skipped with the reason stated, never treated as a plan of zero.
    @Test func aCategoryWithNoAllocationCarriesNothing() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let gifts = try line(name: "Gifts", planned: nil, actual: "850")
        let plan = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [gifts]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )

        #expect(plan.carries.isEmpty)
        let skip = try #require(plan.skips.first)
        #expect(skip.reason == .noAllocation)
    }

    /// Carrying out of a period that has not closed would move a figure that can still change. The
    /// rule is carry, and it still carries nothing until the budget is completed.
    @Test func anOpenPeriodCarriesNothing() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let housing = try line(name: "Housing", planned: "12000", actual: "9500")
        let plan = try BudgetRolloverEngine.plan(
            from: report(for: january, isBudgetCompleted: false, categories: [housing]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )

        #expect(plan.carries.isEmpty)
        let skip = try #require(plan.skips.first)
        #expect(skip.reason == .periodNotCompleted)
    }

    // MARK: Currency and period boundaries

    /// AC: "Currency and period boundaries are respected." One category planned in two currencies
    /// carries two amounts, each in its own currency: nothing is converted or netted here.
    @Test func currenciesCarrySeparately() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let categoryID = UUID()
        let rands = try line(categoryID: categoryID, name: "Housing", currencyCode: "ZAR", planned: "12000", actual: "9500")
        let dollars = try line(categoryID: categoryID, name: "Housing", currencyCode: "USD", planned: "800", actual: "900")
        let plan = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [rands, dollars]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )

        #expect(plan.carries.count == 2)
        #expect(plan.carry(categoryID: categoryID, currencyCode: "ZAR")?.amount == 2500)
        #expect(plan.carry(categoryID: categoryID, currencyCode: "USD")?.amount == -100)
    }

    /// The carry records the period it came from and the period it goes to, so the amount is always
    /// traceable to its source.
    @Test func aCarryRecordsBothPeriods() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let housing = try line(name: "Housing", planned: "12000", actual: "9500")
        let plan = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [housing]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )

        let carry = try #require(plan.carries.first)
        #expect(carry.fromPeriodStartISO == "2026-01-01")
        #expect(carry.toPeriodStartISO == "2026-02-01")
        #expect(plan.fromPeriodStartISO == "2026-01-01")
        #expect(plan.fromPeriodEndISO == "2026-01-31")
        #expect(plan.toPeriodEndISO == "2026-02-28")
    }

    /// A balance moves one period forward along the calendar, never across a gap.
    @Test func theNextPeriodMustFollowTheClosedOne() throws {
        let january = try period(containing: "2026-01-15")
        let march = try period(containing: "2026-03-15")
        let housing = try line(name: "Housing", planned: "12000", actual: "9500")

        #expect(throws: RolloverError.periodsAreNotConsecutive) {
            _ = try BudgetRolloverEngine.plan(
                from: report(for: january, categories: [housing]),
                sourcePeriod: january,
                to: march,
                accountingDay: 1,
                defaultRule: .carry
            )
        }
    }

    /// A report from another period is refused rather than planned against: the amounts would
    /// otherwise be attributed to the wrong period.
    @Test func aReportForAnotherPeriodIsRefused() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let march = try period(containing: "2026-03-15")
        let housing = try line(name: "Housing", planned: "12000", actual: "9500")

        #expect(throws: RolloverError.reportDoesNotMatchPeriod) {
            _ = try BudgetRolloverEngine.plan(
                from: report(for: march, categories: [housing]),
                sourcePeriod: january,
                to: february,
                accountingDay: 1,
                defaultRule: .carry
            )
        }
    }

    // MARK: The closed period does not change

    /// AC: "Historical budgets remain unchanged and traceable." Planning against a completed period
    /// reads it and changes nothing: the budget stays completed, its allocations keep their amounts
    /// and timestamps, and the plan can be produced again with the same result.
    @Test func planningLeavesTheCompletedBudgetUntouched() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let january = try period(containing: "2026-01-15")
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        let housing = try #require(try FinancialCategoryManagement.category(matchingImportedLabel: "Housing", in: context))

        let budget = try BudgetManagement.openBudget(period: january, in: context)
        try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: housing.id,
            amount: try amount("12000"),
            in: context
        )
        var draft = TransactionDraft()
        draft.kind = .expense
        draft.amount = try amount("9500")
        draft.date = try date("2026-01-02")
        draft.descriptionText = "Rent"
        draft.categoryID = housing.id
        _ = try TransactionManagement.create(draft, accountingDay: 1, in: context)
        try BudgetManagement.markCompleted(id: budget.id, in: context)

        let amountsBefore = try BudgetManagement.allocations(forBudgetID: budget.id, in: context)
            .map { "\($0.id)|\($0.amountCanonical)|\($0.updatedAt.timeIntervalSince1970)" }
        let budgetBefore = try #require(try BudgetManagement.budget(id: budget.id, in: context))
        let statusBefore = budgetBefore.statusRawValue
        let completedAtBefore = budgetBefore.completedAt

        let closed = try BudgetVersusActualEngine.report(
            period: january,
            today: try date("2026-02-01"),
            in: context
        )
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let plan = try BudgetRolloverEngine.plan(
            from: closed,
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )

        #expect(plan.carries.first?.amount == 2500)

        // The same period planned again gives the same answer: nothing about the first plan changed
        // the records it read.
        let again = try BudgetRolloverEngine.plan(
            from: closed,
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )
        #expect(again == plan)

        let amountsAfter = try BudgetManagement.allocations(forBudgetID: budget.id, in: context)
            .map { "\($0.id)|\($0.amountCanonical)|\($0.updatedAt.timeIntervalSince1970)" }
        #expect(amountsAfter == amountsBefore)
        let reloaded = try #require(try BudgetManagement.budget(id: budget.id, in: context))
        #expect(reloaded.statusRawValue == statusBefore)
        #expect(reloaded.completedAt == completedAtBefore)
    }
}
