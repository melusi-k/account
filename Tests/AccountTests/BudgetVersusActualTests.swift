import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-09 (issue #84): the period's plan against its record. One test per acceptance criterion, in
/// the issue's order, each written to fail if the rule it names stops holding.
@MainActor
struct BudgetVersusActualTests {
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
        date iso8601: String,
        categoryLabel: String = "Housing"
    ) throws -> TransactionRecord {
        var draft = TransactionDraft()
        draft.kind = .expense
        draft.amount = try amount(value)
        draft.date = try date(iso8601)
        draft.descriptionText = "Payment"
        draft.categoryID = try category(context, categoryLabel).id
        draft.linkedCommitmentID = commitment?.id
        return try TransactionManagement.create(draft, accountingDay: 1, in: context)
    }

    @discardableResult
    private func refund(
        _ context: ModelContext,
        of expense: TransactionRecord,
        amount value: String,
        date iso8601: String
    ) throws -> TransactionRecord {
        var draft = TransactionDraft()
        draft.kind = .refund
        draft.amount = try amount(value, expense.currencyCode)
        draft.date = try date(iso8601)
        draft.descriptionText = "Refund"
        draft.categoryID = expense.categoryID
        draft.refundedTransactionID = expense.id
        return try TransactionManagement.create(draft, accountingDay: 1, in: context)
    }

    private func account(_ context: ModelContext, _ name: String) throws -> FinancialAccountRecord {
        try FinancialAccountManagement.create(name: name, kind: .bank, currencyCode: "ZAR", in: context)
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

    private func report(
        _ context: ModelContext,
        in period: AccountingPeriod,
        today: String = "2026-01-31"
    ) throws -> BudgetVersusActual {
        try BudgetVersusActualEngine.report(period: period, today: try date(today), in: context)
    }

    // MARK: AC-1: category and period totals reconcile to underlying allocations and transactions

    @Test func categoryAndPeriodTotalsReconcileToAllocationsAndTransactions() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        try allocate(context, budgetID: budget.id, label: "Housing", value: "5000")
        try allocate(context, budgetID: budget.id, label: "Groceries", value: "2000")
        try payment(context, amount: "1000", date: "2026-01-05", categoryLabel: "Housing")
        try payment(context, amount: "500", date: "2026-01-06", categoryLabel: "Groceries")

        let report = try report(context, in: january)

        var recordedByCurrency: [String: Decimal] = [:]
        var plannedByCurrency: [String: Decimal] = [:]
        for row in report.categories {
            recordedByCurrency[row.currencyCode, default: 0] += row.actual
            plannedByCurrency[row.currencyCode, default: 0] += (row.planned ?? 0)
        }
        let actuals = try TransactionManagement.actuals(in: january, in: context)
        #expect(recordedByCurrency == actuals.expenses, "every category row adds up to the register's own total")
        #expect(plannedByCurrency == ["ZAR": Decimal(7000)])
        #expect(
            try BudgetManagement.allocatedTotals(budgetID: budget.id, in: context) == plannedByCurrency,
            "the plan's rows add up to the budget's own total"
        )
        #expect(report.periodStartISO == january.startDate.iso8601)
        #expect(report.periodEndISO == january.endDate.iso8601)
    }

    // MARK: AC-2: planned and actual values are never conflated

    @Test func plannedAndActualAreNeverConflated() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        try allocate(context, budgetID: budget.id, label: "Housing", value: "5000")

        let before = try #require(try report(context, in: january).categories.first)
        #expect(before.planned == Decimal(5000))
        #expect(before.actual == Decimal(0))
        #expect(before.hasRecordedMovements == false)
        #expect(before.remaining == Decimal(5000))
        #expect(before.state == .plannedWithoutRecord)

        try payment(context, amount: "2000", date: "2026-01-09", categoryLabel: "Housing")

        let after = try #require(try report(context, in: january).categories.first)
        #expect(after.planned == Decimal(5000), "the plan does not move when money is spent")
        #expect(after.actual == Decimal(2000))
        #expect(after.remaining == Decimal(3000))
        #expect(after.state == .plannedAndRecorded)
        #expect(
            try BudgetManagement.allocatedTotals(budgetID: budget.id, in: context) == ["ZAR": Decimal(5000)],
            "spending never rewrites an allocation"
        )
    }

    // MARK: AC-3: unpaid commitments are not shown as paid expenses

    @Test func anUnpaidCommitmentIsNotShownAsPaidExpense() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")

        let report = try report(context, in: january, today: "2026-01-15")

        #expect(report.committedObligations == ["ZAR": Decimal(9500)], "the plan counts the obligation")
        #expect(report.paidAgainstCommitments.isEmpty, "nothing is paid")
        #expect(report.outstandingCommitments == ["ZAR": Decimal(9500)])
        #expect(report.receivedIncome.isEmpty)
        #expect(report.categories.isEmpty, "an unpaid obligation is not a recorded expense")
    }

    // MARK: AC-4: refunds and transfers follow FIN-08's rules

    @Test func aRefundReducesTheActualAndATransferTouchesNothing() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        let expense = try payment(context, amount: "1000", date: "2026-01-05", categoryLabel: "Housing")
        try refund(context, of: expense, amount: "400", date: "2026-01-08")

        let bank = try account(context, "Bank")
        let savings = try account(context, "Savings")
        var transfer = TransferDraft()
        transfer.fromAccountID = bank.id
        transfer.toAccountID = savings.id
        transfer.amount = try amount("500")
        transfer.date = try date("2026-01-10")
        transfer.descriptionText = "Move to savings"
        try TransactionManagement.recordTransfer(transfer, accountingDay: 1, in: context)

        let report = try report(context, in: january)

        let housing = try #require(report.categories.first)
        #expect(report.categories.count == 1, "a transfer is not spending in any category")
        #expect(housing.actual == Decimal(600), "the refund reduces the expense it names")
        #expect(housing.planned == nil)
        #expect(housing.state == .recordedWithoutPlan)
        #expect(report.receivedIncome.isEmpty, "a transfer is not income")
        #expect(report.paidAgainstCommitments.isEmpty)
    }

    // MARK: AC-5: empty, partial and unavailable data states are explicit

    @Test func emptyPartialAndUnavailableStatesAreExplicit() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")

        let empty = try report(context, in: january)
        #expect(empty.hasBudget == false)
        #expect(empty.categories.isEmpty)
        #expect(empty.gaps.map(\.subject) == [.budget, .plannedIncome])
        #expect(empty.isComplete == false)

        let budget = try BudgetManagement.openBudget(period: january, in: context)
        try allocate(context, budgetID: budget.id, label: "Housing", value: "5000")
        try payment(context, amount: "300", date: "2026-01-07", categoryLabel: "Groceries")

        let partial = try report(context, in: january)
        #expect(partial.hasBudget)
        #expect(partial.categories.contains { $0.state == .plannedWithoutRecord }, "a plan with nothing recorded")
        #expect(partial.categories.contains { $0.state == .recordedWithoutPlan }, "spending with no plan")

        try commitment(context, name: "School fees", firstDue: "2026-01-01", amountText: "", currencyCode: nil)

        let unavailable = try report(context, in: january)
        #expect(unavailable.outstandingCommitments == nil, "a commitment with no amount leaves the total unavailable")
        #expect(unavailable.gaps.contains {
            $0.subject == .paidAndOutstandingCommitments && $0.reason.contains("School fees")
        })
        #expect(unavailable.gaps.contains { $0.subject == .committedObligations })
    }

    // MARK: AC-5: a payment that could not be counted is a stated gap, not a silent omission

    @Test func anUnreconciledPaymentMakesThePaidTotalIncomplete() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")

        var draft = TransactionDraft()
        draft.kind = .expense
        draft.amount = try amount("600", "USD")
        draft.date = try date("2026-01-06")
        draft.descriptionText = "Payment in dollars"
        draft.categoryID = try category(context, "Housing").id
        draft.linkedCommitmentID = rent.id
        try TransactionManagement.create(draft, accountingDay: 1, in: context)

        let report = try report(context, in: january, today: "2026-01-15")

        #expect(report.paidAgainstCommitments.isEmpty, "a payment in another currency is not counted")
        #expect(report.paidAgainstCommitmentsIsComplete == false, "the paid total leaves out money the user recorded")
        #expect(report.outstandingCommitmentsIsComplete == false, "what is outstanding cannot be stated as complete")
        let gap = try #require(report.gaps.first { $0.subject == .unreconciledPayments })
        #expect(gap.reason.contains("Rent"), "the gap names the commitment the payment went toward")
        #expect(gap.reason.contains("another currency"), "the gap carries FIN-08's reason")
        #expect(report.isComplete == false)
    }

    // MARK: AC-5: income with no expectation is stated for the currency it was received in

    @Test func receiptsWithoutAnExpectationAreStatedForTheirCurrency() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")

        var draft = TransactionDraft()
        draft.kind = .income
        draft.amount = try amount("32000")
        draft.date = try date("2026-01-03")
        draft.descriptionText = "Salary"
        draft.categoryID = try category(context, "Salary").id
        try TransactionManagement.create(draft, accountingDay: 1, in: context)

        let report = try report(context, in: january)

        #expect(report.receivedIncome == ["ZAR": Decimal(32000)])
        #expect(report.incomeDifference.isEmpty, "a difference against no expectation is not a number")
        let gap = try #require(report.gaps.first { $0.subject == .receivedIncomeWithoutExpectation })
        #expect(gap.reason.contains("ZAR"), "the gap names the currency the income was received in")
        #expect(report.isComplete == false)
    }

    // MARK: AC-6: copy is factual and non-judgemental

    @Test func theCopyIsFactualAndNonJudgemental() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")

        let reasons = try report(context, in: january).gaps.map(\.reason)
        #expect(reasons.contains("No budget is open for this period, so no allocation is planned."))
        #expect(reasons.contains("No expected income is recorded for this period, so received income has nothing to compare against."))

        let judgement = ["!", "bad", "should", "must", "waste", "irresponsible", "overspend", "warning", "careful", "wrong"]
        for reason in reasons {
            for word in judgement {
                #expect(
                    !reason.lowercased().contains(word),
                    "a gap reason states a fact, it does not judge: \(reason)"
                )
            }
        }
        #expect(CategoryComparisonState.plannedAndRecorded.rawValue == "plannedAndRecorded")
        #expect(CategoryComparisonState.plannedWithoutRecord.rawValue == "plannedWithoutRecord")
        #expect(CategoryComparisonState.recordedWithoutPlan.rawValue == "recordedWithoutPlan")
    }
}
