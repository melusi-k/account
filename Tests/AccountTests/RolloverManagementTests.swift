import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-12 (issue #87): the rules and the carried balances the rollover screen reads and writes.
///
/// The engine in `BudgetRolloverTests` decides what would carry. These tests are about what the app
/// does with that decision: the rule that is stored per category, the balance that only crosses when
/// the person confirms it, and the figures the screen shows once it has.
@MainActor
struct RolloverManagementTests {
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
        try AccountingCalendarEngine.period(containing: date(iso8601), accountingDay: 1)
    }

    private func category(_ context: ModelContext, _ label: String) throws -> FinancialCategoryRecord {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return try #require(try FinancialCategoryManagement.category(matchingImportedLabel: label, in: context))
    }

    private func allocate(_ context: ModelContext, in period: AccountingPeriod, label: String, value: String) throws {
        let budget = try BudgetManagement.openBudget(period: period, in: context)
        try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: try category(context, label).id,
            amount: try amount(value),
            in: context
        )
    }

    private func spend(_ context: ModelContext, label: String, value: String, on iso8601: String) throws {
        var draft = TransactionDraft()
        draft.kind = .expense
        draft.amount = try amount(value)
        draft.date = try date(iso8601)
        draft.descriptionText = "Payment"
        draft.categoryID = try category(context, label).id
        try TransactionManagement.create(draft, accountingDay: 1, in: context)
    }

    /// January with Housing planned 5000 and 4000 spent, so 1000 is left over, and the budget
    /// completed: a period that has closed and can be carried out of.
    private func closedJanuary(_ context: ModelContext) throws -> AccountingPeriod {
        let january = try period(containing: "2026-01-15")
        try allocate(context, in: january, label: "Housing", value: "5000")
        try spend(context, label: "Housing", value: "4000", on: "2026-01-05")
        let budget = try #require(try BudgetManagement.budget(for: january, in: context))
        try BudgetManagement.markCompleted(id: budget.id, in: context)
        return january
    }

    private func plan(_ context: ModelContext, into period: AccountingPeriod) throws -> RolloverPlan {
        try RolloverManagement.plan(into: period, accountingDay: 1, today: try date("2026-02-10"), in: context)
    }

    // MARK: AC-3: a balance crosses only when the person confirms it

    @Test func planningWritesNothingAndConfirmingIsWhatCarries() throws {
        let context = try makeContainer().mainContext
        _ = try closedJanuary(context)
        let february = try period(containing: "2026-02-15")
        let housing = try category(context, "Housing")
        try RolloverManagement.setRule(.carry, for: housing.id, in: context)

        let plan = try plan(context, into: february)
        #expect(plan.carries.count == 1)
        #expect(plan.carries.first?.amount == 1000)
        #expect(try RolloverManagement.events(intoPeriodStarting: february.startDate.iso8601, in: context).isEmpty)

        let written = try RolloverManagement.confirm(plan, in: context)
        #expect(written == 1)
        let events = try RolloverManagement.events(intoPeriodStarting: february.startDate.iso8601, in: context)
        #expect(events.count == 1)
        #expect(events.first?.amountCanonical == "1000")
        #expect(events.first?.currencyCode == "ZAR")
        #expect(events.first?.fromPeriodStartISO == januaryStartISO)
    }

    @Test func confirmingTwiceCarriesTheSameBalanceOnce() throws {
        let context = try makeContainer().mainContext
        _ = try closedJanuary(context)
        let february = try period(containing: "2026-02-15")
        let housing = try category(context, "Housing")
        try RolloverManagement.setRule(.carry, for: housing.id, in: context)
        let plan = try plan(context, into: february)

        #expect(try RolloverManagement.confirm(plan, in: context) == 1)
        #expect(try RolloverManagement.confirm(plan, in: context) == 0)
        #expect(try RolloverManagement.events(intoPeriodStarting: february.startDate.iso8601, in: context).count == 1)
    }

    @Test func theDefaultRuleCarriesNothing() throws {
        let context = try makeContainer().mainContext
        _ = try closedJanuary(context)
        let february = try period(containing: "2026-02-15")

        let plan = try plan(context, into: february)
        #expect(plan.carriesNothing)
        #expect(plan.skips.contains { $0.reason == .resetRule })
        #expect(try RolloverManagement.confirm(plan, in: context) == 0)
        #expect(try RolloverManagement.events(intoPeriodStarting: february.startDate.iso8601, in: context).isEmpty)
    }

    // MARK: A carry is refused from an incomplete spending total

    /// A carry is signed and compounds. Confirming one from a spending total that leaves a row out
    /// writes a figure no record supports into this period and every later one, so it is refused
    /// rather than warned about.
    @Test func aCarryIsRefusedWhenTheSpendingTotalLeavesARowOut() throws {
        let context = try makeContainer().mainContext
        try closedJanuary(context)
        context.insert(TransactionRecord(
            kindRawValue: "expense",
            amountCanonical: "not a number",
            currencyCode: "ZAR",
            dateISO: "2026-01-20",
            periodStartISO: "2026-01-01",
            periodEndISO: "2026-01-31",
            note: "written with an amount the reader cannot parse"
        ))
        try context.save()
        let february = try period(containing: "2026-02-15")
        let housing = try category(context, "Housing")
        try RolloverManagement.setRule(.carry, for: housing.id, in: context)
        let plan = try plan(context, into: february)
        #expect(plan.carries.count == 1, "the plan still says what would carry")

        var refusal: RolloverManagementError?
        do {
            _ = try RolloverManagement.confirm(plan, in: context)
        } catch let error as RolloverManagementError {
            refusal = error
        }
        #expect(refusal == .spendingIsIncomplete)
        #expect(try RolloverManagement.events(intoPeriodStarting: february.startDate.iso8601, in: context).isEmpty)
    }

    // MARK: AC-2: an open period carries nothing out of it

    @Test func anOpenSourceBudgetCarriesNothing() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        try allocate(context, in: january, label: "Housing", value: "5000")
        try spend(context, label: "Housing", value: "4000", on: "2026-01-05")
        let housing = try category(context, "Housing")
        try RolloverManagement.setRule(.carry, for: housing.id, in: context)
        let february = try period(containing: "2026-02-15")

        let plan = try plan(context, into: february)
        #expect(plan.carriesNothing)
        #expect(plan.skips.contains { $0.categoryID == housing.id && $0.reason == .periodNotCompleted })
        #expect(try RolloverManagement.confirm(plan, in: context) == 0)
    }

    // MARK: AC-4: a signed balance, both ways

    @Test func anOverspendCarriesAsANegativeAmount() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        try allocate(context, in: january, label: "Housing", value: "5000")
        try spend(context, label: "Housing", value: "5500", on: "2026-01-05")
        let budget = try #require(try BudgetManagement.budget(for: january, in: context))
        try BudgetManagement.markCompleted(id: budget.id, in: context)
        let housing = try category(context, "Housing")
        try RolloverManagement.setRule(.carry, for: housing.id, in: context)
        let february = try period(containing: "2026-02-15")

        let plan = try plan(context, into: february)
        #expect(plan.carries.first?.amount == -500)
        #expect(try RolloverManagement.confirm(plan, in: context) == 1)
        let events = try RolloverManagement.events(intoPeriodStarting: february.startDate.iso8601, in: context)
        #expect(events.first?.amountCanonical == "-500")
        #expect(events.first?.amount?.decimalValue == -500)
    }

    // MARK: AC-5: a completed period is history

    @Test func aCompletedTargetPeriodRefusesNewEvents() throws {
        let context = try makeContainer().mainContext
        _ = try closedJanuary(context)
        let february = try period(containing: "2026-02-15")
        let housing = try category(context, "Housing")
        try RolloverManagement.setRule(.carry, for: housing.id, in: context)
        let plan = try plan(context, into: february)
        let februaryBudget = try BudgetManagement.openBudget(period: february, in: context)
        try BudgetManagement.markCompleted(id: februaryBudget.id, in: context)

        #expect(throws: RolloverManagementError.targetPeriodIsCompleted) {
            try RolloverManagement.confirm(plan, in: context)
        }
        #expect(try RolloverManagement.events(intoPeriodStarting: february.startDate.iso8601, in: context).isEmpty)
    }

    // MARK: AC-1: opening balance, new allocation, actual spending, closing balance

    @Test func aConfirmedCarryIsThePeriodsOpeningBalance() throws {
        let context = try makeContainer().mainContext
        _ = try closedJanuary(context)
        let february = try period(containing: "2026-02-15")
        let housing = try category(context, "Housing")
        try RolloverManagement.setRule(.carry, for: housing.id, in: context)
        let plan = try plan(context, into: february)
        #expect(try RolloverManagement.confirm(plan, in: context) == 1)

        try allocate(context, in: february, label: "Housing", value: "2000")
        try spend(context, label: "Housing", value: "500", on: "2026-02-05")

        let report = try BudgetVersusActualEngine.report(
            period: february,
            today: try date("2026-02-10"),
            in: context
        )
        let row = try #require(report.categories.first { $0.categoryID == housing.id && $0.currencyCode == "ZAR" })
        #expect(row.opening == 1000)
        #expect(row.planned == 2000)
        #expect(row.actual == 500)
        #expect(row.closing == 2500)
        #expect(row.state == .plannedAndRecorded)
    }

    @Test func aClosingBalanceIsNotCountedWithoutABalanceOrAPlan() {
        func row(opening: Decimal?, planned: Decimal?, actual: Decimal) -> CategoryPlanVersusActual {
            CategoryPlanVersusActual(
                categoryID: UUID(),
                name: "Housing",
                currencyCode: "ZAR",
                opening: opening,
                planned: planned,
                actual: actual,
                hasRecordedMovements: actual != 0,
                state: .plannedAndRecorded
            )
        }
        #expect(row(opening: nil, planned: nil, actual: 100).closing == nil)
        #expect(row(opening: nil, planned: 500, actual: 100).closing == 400)
        #expect(row(opening: -200, planned: nil, actual: 100).closing == -300)
        // A carried surplus is money this period may spend, so going past it is what "over" means.
        #expect(row(opening: 1000, planned: 2000, actual: 2500).overPlan == nil)
        #expect(row(opening: 1000, planned: 2000, actual: 3500).overPlan == 500)
    }

    // MARK: The rule itself

    @Test func aRuleIsReplacedInPlaceAndAnUnknownValueIsReported() throws {
        let context = try makeContainer().mainContext
        let housing = try category(context, "Housing")

        try RolloverManagement.setRule(.carry, for: housing.id, in: context)
        try RolloverManagement.setRule(.reset, for: housing.id, in: context)
        #expect(try RolloverManagement.ruleSet(in: context).rules[housing.id] == .reset)

        let records = try context.fetch(FetchDescriptor<RolloverRuleRecord>())
        #expect(records.count == 1)
        records[0].ruleRawValue = "carryForward"
        try context.save()

        let stored = try RolloverManagement.ruleSet(in: context)
        #expect(stored.rules[housing.id] == nil)
        #expect(stored.unreadable.contains(housing.id))
    }

    // MARK: A confirmed carry is correctable while the period it landed in is open

    @Test func removingACarryRecomputesThePeriod() throws {
        let context = try makeContainer().mainContext
        _ = try closedJanuary(context)
        let february = try period(containing: "2026-02-15")
        let housing = try category(context, "Housing")
        try RolloverManagement.setRule(.carry, for: housing.id, in: context)
        let plan = try plan(context, into: february)
        #expect(try RolloverManagement.confirm(plan, in: context) == 1)
        try allocate(context, in: february, label: "Housing", value: "2000")
        try spend(context, label: "Housing", value: "500", on: "2026-02-05")

        let event = try #require(try RolloverManagement.events(intoPeriodStarting: february.startDate.iso8601, in: context).first)
        try RolloverManagement.remove(eventID: event.id, from: february, in: context)

        #expect(try RolloverManagement.events(intoPeriodStarting: february.startDate.iso8601, in: context).isEmpty)
        let report = try BudgetVersusActualEngine.report(period: february, today: try date("2026-02-10"), in: context)
        let row = try #require(report.categories.first { $0.categoryID == housing.id && $0.currencyCode == "ZAR" })
        #expect(row.opening == nil)
        #expect(row.planned == 2000)
        #expect(row.closing == 1500)
    }

    @Test func aCompletedTargetPeriodRefusesRemoval() throws {
        let context = try makeContainer().mainContext
        _ = try closedJanuary(context)
        let february = try period(containing: "2026-02-15")
        let housing = try category(context, "Housing")
        try RolloverManagement.setRule(.carry, for: housing.id, in: context)
        let plan = try plan(context, into: february)
        #expect(try RolloverManagement.confirm(plan, in: context) == 1)
        let event = try #require(try RolloverManagement.events(intoPeriodStarting: february.startDate.iso8601, in: context).first)

        let februaryBudget = try BudgetManagement.openBudget(period: february, in: context)
        try BudgetManagement.markCompleted(id: februaryBudget.id, in: context)

        #expect(throws: RolloverManagementError.targetPeriodIsCompleted) {
            try RolloverManagement.remove(eventID: event.id, from: february, in: context)
        }
        #expect(try RolloverManagement.events(intoPeriodStarting: february.startDate.iso8601, in: context).count == 1)
    }

    @Test func aChangedSourceSurfacesAMismatchRatherThanRewritingTheEvent() throws {
        let context = try makeContainer().mainContext
        let january = try closedJanuary(context)
        let february = try period(containing: "2026-02-15")
        let housing = try category(context, "Housing")
        try RolloverManagement.setRule(.carry, for: housing.id, in: context)
        let confirmedPlan = try plan(context, into: february)
        #expect(try RolloverManagement.confirm(confirmedPlan, in: context) == 1)
        let event = try #require(try RolloverManagement.events(intoPeriodStarting: february.startDate.iso8601, in: context).first)

        let januaryReport = try BudgetVersusActualEngine.report(period: january, today: try date("2026-02-10"), in: context)
        let matched = RolloverManagement.carriedIn(
            events: [event],
            sourceReport: januaryReport,
            categoryNames: [housing.id: "Housing"]
        )
        #expect(matched.first?.matchesSource == true)
        #expect(matched.first?.sourceClosing == 1000)

        // The source's plan moves after the carry was confirmed, the way an amendment or a restore
        // can move it. The event is left exactly as it was.
        let januaryBudget = try #require(try BudgetManagement.budget(for: january, in: context))
        let allocation = try #require(try BudgetManagement.allocation(
            budgetID: januaryBudget.id,
            categoryID: housing.id,
            in: context
        ))
        allocation.amountCanonical = "4500"
        try context.save()

        let movedReport = try BudgetVersusActualEngine.report(period: january, today: try date("2026-02-10"), in: context)
        let moved = RolloverManagement.carriedIn(
            events: [event],
            sourceReport: movedReport,
            categoryNames: [housing.id: "Housing"]
        )
        let check = try #require(moved.first)
        #expect(check.carried == 1000)
        #expect(check.sourceClosing == 500)
        #expect(check.matchesSource == false)
        #expect(try RolloverManagement.events(intoPeriodStarting: february.startDate.iso8601, in: context).first?.amountCanonical == "1000")

        // Carrying the new figure is the person's move, and it is two steps: remove, then confirm.
        try RolloverManagement.remove(eventID: event.id, from: february, in: context)
        let recarried = try plan(context, into: february)
        #expect(recarried.carries.first?.amount == 500)
        #expect(try RolloverManagement.confirm(recarried, in: context) == 1)
        #expect(try RolloverManagement.events(intoPeriodStarting: february.startDate.iso8601, in: context).first?.amountCanonical == "500")
    }

    // MARK: AC-1: every screen reads the same opening balance

    @Test func theBudgetAndTheReviewReadTheConfirmedCarry() throws {
        let context = try makeContainer().mainContext
        _ = try closedJanuary(context)
        let february = try period(containing: "2026-02-15")
        let housing = try category(context, "Housing")
        try RolloverManagement.setRule(.carry, for: housing.id, in: context)
        let plan = try plan(context, into: february)
        #expect(try RolloverManagement.confirm(plan, in: context) == 1)
        try allocate(context, in: february, label: "Housing", value: "2000")
        try spend(context, label: "Housing", value: "500", on: "2026-02-05")

        let budget = try #require(try BudgetManagement.budget(for: february, in: context))
        let summary = try BudgetManagement.summary(budgetID: budget.id, in: context)
        #expect(summary.carriedIn["ZAR"] == 1000)
        #expect(summary.allocated["ZAR"] == 2000)
        #expect(summary.currencyCodes.contains("ZAR"))

        let review = try MonthlyReviewEngine.review(period: february, today: try date("2026-02-10"), in: context)
        let section = try #require(review.sections.first { $0.kind == .categories })
        let line = try #require(section.lines.first { $0.key == "category|\(housing.id.uuidString)|ZAR" })
        #expect(line.planned == 2000)
        #expect(line.carriedIn == 1000)
        #expect(line.actual == 500)
        #expect(line.closing == 2500)
    }

    @Test func aPeriodWithNoCarryIsUnchanged() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        try allocate(context, in: january, label: "Housing", value: "5000")
        try spend(context, label: "Housing", value: "2000", on: "2026-01-05")

        let report = try BudgetVersusActualEngine.report(period: january, today: try date("2026-01-20"), in: context)
        let row = try #require(report.categories.first { $0.name == "Housing" })
        #expect(row.opening == nil)
        #expect(row.planned == 5000)
        #expect(row.actual == 2000)
        #expect(row.closing == 3000)
        #expect(row.overPlan == nil)

        let budget = try #require(try BudgetManagement.budget(for: january, in: context))
        #expect(try BudgetManagement.summary(budgetID: budget.id, in: context).carriedIn.isEmpty)
    }

    // MARK: Available to allocate: income left plus what carried in

    @Test func availableIsIncomeLeftPlusWhatCarriedIn() throws {
        let context = try makeContainer().mainContext
        _ = try closedJanuary(context)
        let february = try period(containing: "2026-02-15")
        let housing = try category(context, "Housing")
        try RolloverManagement.setRule(.carry, for: housing.id, in: context)
        let plan = try plan(context, into: february)
        #expect(try RolloverManagement.confirm(plan, in: context) == 1)
        try allocate(context, in: february, label: "Housing", value: "2000")
        _ = try IncomeManagement.createEvent(
            sourceID: nil,
            expectedDate: try date("2026-02-05"),
            amount: try amount("5000"),
            note: nil,
            accountingDay: 1,
            in: context
        )

        let budget = try #require(try BudgetManagement.budget(for: february, in: context))
        let summary = try BudgetManagement.summary(budgetID: budget.id, in: context)
        #expect(summary.unallocated?["ZAR"] == 3000)
        #expect(summary.carriedIn["ZAR"] == 1000)
        #expect(summary.available?["ZAR"] == 4000)
    }

    @Test func availableIsWhatCarriedInWhenNothingIsExpected() throws {
        let context = try makeContainer().mainContext
        _ = try closedJanuary(context)
        let february = try period(containing: "2026-02-15")
        let housing = try category(context, "Housing")
        try RolloverManagement.setRule(.carry, for: housing.id, in: context)
        let plan = try plan(context, into: february)
        #expect(try RolloverManagement.confirm(plan, in: context) == 1)

        // A budget has to exist for the period before there is a summary to read, and this test is
        // about a period whose only money is what carried in.
        let februaryBudget = try BudgetManagement.openBudget(period: february, in: context)
        let summary = try BudgetManagement.summary(budgetID: februaryBudget.id, in: context)
        #expect(summary.unallocated == nil)
        #expect(summary.available?["ZAR"] == 1000)
        #expect(summary.availableUnavailableReason == nil)
    }

    @Test func availableGoesNegativeWhenThePlanIsBeyondWhatThePeriodHas() throws {
        let context = try makeContainer().mainContext
        _ = try closedJanuary(context)
        let february = try period(containing: "2026-02-15")
        let housing = try category(context, "Housing")
        try RolloverManagement.setRule(.carry, for: housing.id, in: context)
        let plan = try plan(context, into: february)
        #expect(try RolloverManagement.confirm(plan, in: context) == 1)
        // 1000 carried in, 5000 planned, and nothing expected: the period is 4000 short.
        try allocate(context, in: february, label: "Housing", value: "5000")

        let budget = try #require(try BudgetManagement.budget(for: february, in: context))
        let summary = try BudgetManagement.summary(budgetID: budget.id, in: context)
        #expect(summary.available?["ZAR"] == -4000)
        #expect(summary.isOverspent)
        #expect(summary.unallocated == nil)
    }

    @Test func aPeriodWithNeitherSaysSo() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        let summary = try BudgetManagement.summary(budgetID: budget.id, in: context)
        #expect(summary.available == nil)
        #expect(summary.availableUnavailableReason?.contains("nothing was carried into it") == true)
    }

    private var januaryStartISO: String { "2026-01-01" }
}
