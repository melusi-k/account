import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-06 (issue #81): the commitments the user already has, counted into the period's plan. Mapped
/// to the issue's six acceptance criteria. The line these tests hold: an obligation is capacity, not
/// spending, and it is counted exactly once.
@MainActor
struct CommitmentCapacityTests {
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

    private func starterCategory(_ context: ModelContext) throws -> CategoryRecord {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        return try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
    }

    /// A commitment created the way the app creates one, so eligibility comes from the real schedule.
    @discardableResult
    private func commitment(
        _ context: ModelContext,
        name: String,
        kind: CommitmentKind = .recurring,
        frequency: RecurrenceFrequency = .monthly,
        firstDue: String,
        activation: String? = nil,
        amountText: String = "200.00",
        currencyCode: String? = "ZAR",
        accountingDay: Int = 1
    ) throws -> CommitmentRecord {
        let category = try starterCategory(context)
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = category.id
        draft.kind = kind
        if kind == .onceOff {
            draft.onceOffDueDate = try date(firstDue)
        } else {
            draft.recurringFirstDueDate = try date(firstDue)
            draft.recurringActivationDate = try date(activation ?? firstDue)
            draft.recurringFrequency = frequency
        }
        draft.amountText = amountText
        draft.currencyCode = currencyCode
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let record = try CommitmentManagement.createCommitment(validated, accountingDay: accountingDay, in: context)
        try context.save()
        return record
    }

    private func obligations(
        _ context: ModelContext,
        in period: AccountingPeriod,
        today: String
    ) throws -> [CommitmentObligation] {
        try CommitmentCapacity.obligations(period: period, today: try date(today), in: context)
    }

    // MARK: AC-1: eligible obligations appear automatically

    @Test func anExistingCommitmentAppearsInThePlanWithoutBeingReEntered() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        let january = try period(containing: "2026-01-15")

        let listed = try obligations(context, in: january, today: "2026-01-15")
        #expect(listed.map(\.commitmentID) == [rent.id])
        #expect(listed.first?.name == "Rent")
        #expect(listed.first?.occurrenceCount == 1)
        #expect(listed.first?.totalScheduledAmount == Decimal(9500))

        // The user re-enters nothing: the plan carries the obligation and no allocation exists.
        let totals = try CommitmentCapacity.committedTotals(period: january, in: context)
        #expect(totals == .amounts(["ZAR": Decimal(9500)]))
        #expect(try context.fetch(FetchDescriptor<BudgetAllocationRecord>()).isEmpty)
    }

    // MARK: AC-2: weekly and fortnightly count actual occurrences

    @Test func weeklyRecurrenceCountsTheOccurrencesInThePeriod() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try commitment(context, name: "Cleaning", frequency: .weekly, firstDue: "2026-01-02")

        // January 2026 has five Fridays, February four: PRD-002 example E3.
        let january = try period(containing: "2026-01-15")
        let januaryTotals = try CommitmentCapacity.committedTotals(period: january, in: context)
        #expect(januaryTotals == .amounts(["ZAR": Decimal(1000)]))
        let januaryObligations = try obligations(context, in: january, today: "2026-01-15")
        #expect(januaryObligations.first?.occurrenceCount == 5)
        #expect(januaryObligations.first?.firstOccurrenceISO == "2026-01-02")

        let february = try period(containing: "2026-02-15")
        let februaryTotals = try CommitmentCapacity.committedTotals(period: february, in: context)
        #expect(februaryTotals == .amounts(["ZAR": Decimal(800)]))
        #expect(try obligations(context, in: february, today: "2026-02-15").first?.occurrenceCount == 4)
    }

    @Test func fortnightlyRecurrenceCountsEverySecondOccurrence() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try commitment(context, name: "Garden service", frequency: .fortnightly, firstDue: "2026-01-02")
        let january = try period(containing: "2026-01-15")

        let listed = try obligations(context, in: january, today: "2026-01-15")
        #expect(listed.first?.occurrenceCount == 3, "2, 16 and 30 January")
        #expect(try CommitmentCapacity.committedTotals(period: january, in: context) == .amounts(["ZAR": Decimal(600)]))
    }

    // MARK: AC-3: paused, ended and not-yet-due follow the approved rules

    @Test func aPauseRemovesOnlyTheOccurrencesItCovers() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let cleaning = try commitment(context, name: "Cleaning", frequency: .weekly, firstDue: "2026-01-02")
        try CommitmentManagement.pauseCommitment(id: cleaning.id, from: try date("2026-01-15"), in: context)
        let january = try period(containing: "2026-01-15")

        let listed = try obligations(context, in: january, today: "2026-01-31")
        #expect(listed.first?.occurrenceCount == 2, "only 2 and 9 January survive the pause")
        #expect(try CommitmentCapacity.committedTotals(period: january, in: context) == .amounts(["ZAR": Decimal(400)]))
    }

    @Test func anEndedCommitmentStopsCountingFromItsEndDate() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let cleaning = try commitment(context, name: "Cleaning", frequency: .weekly, firstDue: "2026-01-02")
        try CommitmentManagement.endCommitment(id: cleaning.id, effectiveEndDate: try date("2026-01-10"), in: context)
        let january = try period(containing: "2026-01-15")
        let february = try period(containing: "2026-02-15")

        #expect(try CommitmentCapacity.committedTotals(period: january, in: context) == .amounts(["ZAR": Decimal(400)]))
        #expect(try CommitmentCapacity.committedTotals(period: february, in: context) == .none)
        #expect(try obligations(context, in: february, today: "2026-02-15").isEmpty)
    }

    @Test func aCommitmentDueInALaterPeriodDoesNotCountYet() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try commitment(context, name: "Annual insurance", kind: .onceOff, firstDue: "2026-02-10", amountText: "4800.00")

        let january = try period(containing: "2026-01-15")
        #expect(try CommitmentCapacity.committedTotals(period: january, in: context) == .none)
        #expect(try obligations(context, in: january, today: "2026-01-15").isEmpty)

        let february = try period(containing: "2026-02-15")
        let listed = try obligations(context, in: february, today: "2026-01-15")
        #expect(listed.first?.state == .notYetDue, "due in the period, but not yet due today")
        #expect(try obligations(context, in: february, today: "2026-02-11").first?.state == .due)
    }

    @Test func aCommitmentWithNoAmountKeepsTheTotalUnavailable() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try commitment(context, name: "School fees", firstDue: "2026-01-01", amountText: "", currencyCode: nil)
        let january = try period(containing: "2026-01-15")

        let listed = try obligations(context, in: january, today: "2026-01-15")
        #expect(listed.count == 1, "the obligation still appears, with no amount")
        #expect(listed.first?.scheduledAmount == nil)
        #expect(listed.first?.totalScheduledAmount == nil)

        let totals = try CommitmentCapacity.committedTotals(period: january, in: context)
        guard case .unavailable(let reason) = totals else {
            Issue.record("a commitment with no amount must leave the total unavailable")
            return
        }
        #expect(reason.contains("School fees"))
    }

    // MARK: AC-4: unpaid obligations consume capacity, not spending

    @Test func anUnpaidObligationUsesCapacityWithoutBecomingSpending() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        _ = try IncomeManagement.createEvent(
            sourceID: nil,
            expectedDate: try date("2026-01-05"),
            amount: try amount("32000.00"),
            note: nil,
            accountingDay: 1,
            in: context
        )
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        let groceries = try #require(try FinancialCategoryManagement.category(matchingImportedLabel: "Groceries", in: context))
        _ = try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: groceries.id,
            amount: try amount("4000.00"),
            in: context
        )

        let summary = try BudgetManagement.summary(budgetID: budget.id, in: context)
        #expect(summary.committedObligations == ["ZAR": Decimal(9500)])
        #expect(summary.committedObligationsUnavailableReason == nil)
        #expect(summary.allocated == ["ZAR": Decimal(4000)])
        #expect(summary.unallocated == ["ZAR": Decimal(18500)], "32,000 - 9,500 - 4,000")

        // Nothing was spent by being planned: no transaction exists and nothing was received.
        #expect(try context.fetch(FetchDescriptor<TransactionRecord>()).isEmpty)
        #expect(try IncomeManagement.receivedTotals(in: context, period: january).isEmpty)
    }

    // MARK: AC-5: a linked payment never deducts the obligation twice

    @Test func aLinkedPaymentIsSpendingAndLeavesTheCapacityAlone() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        _ = try IncomeManagement.createEvent(
            sourceID: nil,
            expectedDate: try date("2026-01-05"),
            amount: try amount("32000.00"),
            note: nil,
            accountingDay: 1,
            in: context
        )
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        let before = try BudgetManagement.summary(budgetID: budget.id, in: context)

        // A payment linked to the commitment: an expense in the period, which is what FIN-07's
        // register records and FIN-08 reconciles.
        context.insert(TransactionRecord(
            kindRawValue: TransactionKind.expense.rawValue,
            amountCanonical: "9500",
            currencyCode: "ZAR",
            dateISO: "2026-01-02",
            periodStartISO: january.startDate.iso8601,
            periodEndISO: january.endDate.iso8601,
            linkedCommitmentID: rent.id,
            createdAt: t0,
            updatedAt: t0
        ))
        try context.save()

        let after = try BudgetManagement.summary(budgetID: budget.id, in: context)
        #expect(after.committedObligations == before.committedObligations, "the obligation is counted once")
        #expect(after.unallocated == before.unallocated, "a payment never changes planned capacity")
        #expect(try IncomeManagement.receivedTotals(in: context, period: january).isEmpty, "an expense is not income")

        let listed = try obligations(context, in: january, today: "2026-01-15")
        #expect(listed.first?.state == .paid)
        #expect(listed.first?.paidAmount == Decimal(9500))
        #expect(try context.fetch(FetchDescriptor<BudgetAllocationRecord>()).isEmpty)
    }

    @Test func aPartialPaymentIsStatedAsPartlyPaid() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        let january = try period(containing: "2026-01-15")
        context.insert(TransactionRecord(
            kindRawValue: TransactionKind.expense.rawValue,
            amountCanonical: "4000",
            currencyCode: "ZAR",
            dateISO: "2026-01-02",
            periodStartISO: january.startDate.iso8601,
            periodEndISO: january.endDate.iso8601,
            linkedCommitmentID: rent.id,
            createdAt: t0,
            updatedAt: t0
        ))
        try context.save()

        let listed = try obligations(context, in: january, today: "2026-01-15")
        #expect(listed.first?.state == .partiallyPaid)
        #expect(try CommitmentCapacity.committedTotals(period: january, in: context) == .amounts(["ZAR": Decimal(9500)]))
    }

    // MARK: AC-6: the existing rules stay the only ones that decide eligibility

    @Test func theCountMatchesTheExistingEligibilityEngine() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try commitment(context, name: "Cleaning", frequency: .weekly, firstDue: "2026-01-02")
        try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        try commitment(context, name: "Insurance", kind: .onceOff, firstDue: "2026-01-20", amountText: "800.00")
        let january = try period(containing: "2026-01-15")

        let eligible = try MonthlyAccountStore.eligibleSet(in: january, in: context)
        let listed = try obligations(context, in: january, today: "2026-01-15")
        #expect(listed.count == eligible.count)
        for obligation in listed {
            #expect(eligible[obligation.commitmentID]?.count == obligation.occurrenceCount)
        }

        // The monthly account itself is still offered for this period: nothing here consumed it.
        let overview = try MonthlyAccountStore.overview(for: january, in: context)
        #expect(overview.availability != .empty)
        #expect(try BudgetManagement.committedObligations(period: january, in: context)
            == .amounts(["ZAR": Decimal(1000 + 9500 + 800)]))
    }
}
