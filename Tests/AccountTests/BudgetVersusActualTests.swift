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

    /// One expected income event for the period. A nil amount is an expectation the reader cannot
    /// count, which is what the planned-income gap is about.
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

    /// A January with nothing missing: an open budget with an allocation, an expected income amount,
    /// a commitment due in the month and a payment in the commitment's own currency.
    @discardableResult
    private func completePeriod(_ context: ModelContext) throws -> AccountingPeriod {
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        try allocate(context, budgetID: budget.id, label: "Housing", value: "12000")
        try expectedIncome(context)
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        try payment(context, toward: rent, amount: "9500", date: "2026-01-02")
        return january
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
        #expect(before.closing == Decimal(5000))
        #expect(before.state == .plannedWithoutRecord)

        try payment(context, amount: "2000", date: "2026-01-09", categoryLabel: "Housing")

        let after = try #require(try report(context, in: january).categories.first)
        #expect(after.planned == Decimal(5000), "the plan does not move when money is spent")
        #expect(after.actual == Decimal(2000))
        #expect(after.closing == Decimal(3000))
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


    // MARK: AC-5: a period with nothing missing reports itself complete

    @Test func aCompletePeriodReportsCompleteTotals() throws {
        let context = try makeContainer().mainContext
        let january = try completePeriod(context)
        // A receipt the reader can read, so the period's income is counted rather than merely absent.
        var salary = TransactionDraft()
        salary.kind = .income
        salary.amount = try amount("32000")
        salary.date = try date("2026-01-05")
        salary.descriptionText = "Salary"
        try TransactionManagement.create(salary, accountingDay: 1, in: context)

        let open = try report(context, in: january, today: "2026-01-15")

        #expect(open.gaps.map(\.subject) == [], "nothing in this period is missing, income or otherwise")
        #expect(open.isComplete)
        #expect(open.receivedIncome == ["ZAR": Decimal(32000)], "the receipt that reads is counted")
        #expect(open.receivedIncomeIsComplete, "every income row in this period could be read")
        #expect(open.spendingIsComplete, "every expense row in this period could be read")
        #expect(open.plannedIncomeIsComplete)
        #expect(open.paidAgainstCommitmentsIsComplete)
        #expect(open.outstandingCommitmentsIsComplete)
        #expect(open.paidAgainstCommitments == ["ZAR": Decimal(9500)])
        #expect(open.outstandingCommitments == ["ZAR": Decimal(0)])
        #expect(open.isBudgetCompleted == false, "an open budget is not a completed one")

        let budget = try #require(try BudgetManagement.budget(for: january, in: context))
        try BudgetManagement.markCompleted(id: budget.id, in: context)

        let completed = try report(context, in: january, today: "2026-01-15")
        #expect(completed.isBudgetCompleted, "a completed budget reports itself completed")
    }

    // MARK: AC-5: a payment that could not be counted is a stated gap, not a silent omission

    @Test func aForeignCurrencyPaymentIsStatedInAnOtherwiseCompletePeriod() throws {
        let context = try makeContainer().mainContext
        let january = try completePeriod(context)
        let rent = try #require(try context.fetch(FetchDescriptor<CommitmentRecord>()).first)
        try payment(context, toward: rent, amount: "600", currencyCode: "USD", date: "2026-01-06")

        let report = try report(context, in: january, today: "2026-01-15")

        #expect(
            report.gaps.map(\.subject) == [.unreconciledPayments],
            "the incompleteness comes from that payment and nothing else"
        )
        #expect(report.paidAgainstCommitments == ["ZAR": Decimal(9500)], "the counted payment is still counted")
        #expect(report.paidAgainstCommitmentsIsComplete == false, "the paid total leaves out money the user recorded")
        #expect(report.outstandingCommitmentsIsComplete == false)
        #expect(report.isComplete == false)

        let gap = try #require(report.gaps.first)
        #expect(gap.reason.contains("Rent"), "the gap names the commitment the payment went toward")
        #expect(gap.reason.contains("another currency"), "the gap carries FIN-08's reason")
    }

    // MARK: AC-5: income with no expectation is stated for the currency it was received in

    @Test func receiptsWithoutAnExpectationAreStatedForTheirCurrency() throws {
        let context = try makeContainer().mainContext
        let january = try completePeriod(context)

        var draft = TransactionDraft()
        draft.kind = .income
        draft.amount = try amount("500", "USD")
        draft.date = try date("2026-01-08")
        draft.descriptionText = "Consulting"
        try TransactionManagement.create(draft, accountingDay: 1, in: context)

        let report = try report(context, in: january, today: "2026-01-15")

        #expect(report.gaps.map(\.subject) == [.receivedIncomeWithoutExpectation])
        #expect(report.receivedIncome == ["USD": Decimal(500)])
        #expect(
            report.incomeDifference == ["ZAR": Decimal(-32000)],
            "a difference against no expectation is not a number"
        )
        #expect(report.isComplete == false)

        let gap = try #require(report.gaps.first)
        #expect(gap.reason.contains("USD"), "the gap names the currency the income was received in")
    }

    // MARK: AC-5: an expectation with no amount is a stated gap

    @Test func anExpectationWithoutAnAmountIsAGap() throws {
        let context = try makeContainer().mainContext
        let january = try completePeriod(context)
        try expectedIncome(context, amount: nil, on: "2026-01-20")

        let report = try report(context, in: january, today: "2026-01-15")

        #expect(report.gaps.map(\.subject) == [.expectedIncomeWithoutAmount])
        #expect(report.plannedIncomeIsComplete == false)
        #expect(report.plannedIncome == ["ZAR": Decimal(32000)], "an expectation with no amount is not counted as zero")
        #expect(report.isComplete == false)

        let gap = try #require(report.gaps.first)
        #expect(gap.reason.contains("2026-01-20"), "the gap names the expectation it leaves out")
    }

    // MARK: AC-5: a payment whose commitment has no line in the period is a stated gap

    @Test func aPaymentWithoutACommitmentLineIsAGap() throws {
        let context = try makeContainer().mainContext
        let january = try completePeriod(context)
        let schoolFees = try commitment(context, name: "School fees", firstDue: "2026-02-01", amountText: "2000.00")
        try payment(context, toward: schoolFees, amount: "2000", date: "2026-01-04")

        let report = try report(context, in: january, today: "2026-01-15")

        #expect(
            report.gaps.map(\.subject) == [.paymentsWithoutCommitmentLine],
            "a payment for a commitment outside the period is not left out in silence"
        )
        #expect(report.paidAgainstCommitments == ["ZAR": Decimal(9500)], "the orphan payment is not added to the total")
        #expect(report.outstandingCommitments == ["ZAR": Decimal(0)], "and nothing is recomputed from it")
        #expect(report.paidAgainstCommitmentsIsComplete == false)
        #expect(report.outstandingCommitmentsIsComplete == false)
        #expect(report.isComplete == false)

        let gap = try #require(report.gaps.first)
        #expect(gap.reason.contains("School fees"), "the gap names the commitment the payment went toward")
        #expect(gap.reason.contains("2026-01-04"), "the gap says when the payment was made")
        #expect(gap.reason.contains("2000 ZAR"), "the gap says what the payment was")
    }

    // MARK: AC-6: copy is factual and non-judgemental

    @Test func theCopyIsFactualAndNonJudgemental() throws {
        let emptyContext = try makeContainer().mainContext
        let emptyJanuary = try period(containing: "2026-01-15")
        var reasons = try report(emptyContext, in: emptyJanuary).gaps.map(\.reason)

        let foreignContext = try makeContainer().mainContext
        let foreignJanuary = try completePeriod(foreignContext)
        let rent = try #require(try foreignContext.fetch(FetchDescriptor<CommitmentRecord>()).first)
        try payment(foreignContext, toward: rent, amount: "600", currencyCode: "USD", date: "2026-01-06")
        reasons += try report(foreignContext, in: foreignJanuary, today: "2026-01-15").gaps.map(\.reason)

        let orphanContext = try makeContainer().mainContext
        let orphanJanuary = try completePeriod(orphanContext)
        let fees = try commitment(orphanContext, name: "School fees", firstDue: "2026-02-01", amountText: "2000.00")
        try payment(orphanContext, toward: fees, amount: "2000", date: "2026-01-04")
        reasons += try report(orphanContext, in: orphanJanuary, today: "2026-01-15").gaps.map(\.reason)

        let expectationContext = try makeContainer().mainContext
        let expectationJanuary = try completePeriod(expectationContext)
        try expectedIncome(expectationContext, amount: nil, on: "2026-01-20")
        reasons += try report(expectationContext, in: expectationJanuary, today: "2026-01-15").gaps.map(\.reason)

        let receiptContext = try makeContainer().mainContext
        let receiptJanuary = try completePeriod(receiptContext)
        var draft = TransactionDraft()
        draft.kind = .income
        draft.amount = try amount("500", "USD")
        draft.date = try date("2026-01-08")
        draft.descriptionText = "Consulting"
        try TransactionManagement.create(draft, accountingDay: 1, in: receiptContext)
        reasons += try report(receiptContext, in: receiptJanuary, today: "2026-01-15").gaps.map(\.reason)

        #expect(reasons.contains("No budget is open for this period, so no allocation is planned."))
        #expect(reasons.contains("No expected income is recorded for this period, so received income has nothing to compare against."))
        #expect(reasons.contains { $0.contains("another currency") })
        #expect(reasons.contains { $0.contains("no line in this period") })
        #expect(reasons.contains { $0.contains("no expected income for this period") })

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
        #expect(CategoryComparisonState.savedWithoutPlan.rawValue == "savedWithoutPlan")
    }

    // MARK: A receipt the reader cannot read leaves received income incomplete

    /// A row whose amount string does not parse is skipped by the income reader. Without a flag the
    /// report then shows a finished income total that quietly leaves the receipt out, which is the
    /// same fault as an unreadable stored commitment row: the figure looks complete and is not.
    @Test func aReceiptTheReaderCannotReadLeavesReceivedIncomeIncomplete() throws {
        let context = try makeContainer().mainContext
        let january = try completePeriod(context)
        // One receipt that reads, and one that does not, in an otherwise complete period.
        var draft = TransactionDraft()
        draft.kind = .income
        draft.amount = try amount("32000")
        draft.date = try date("2026-01-05")
        draft.descriptionText = "Salary"
        try TransactionManagement.create(draft, accountingDay: 1, in: context)
        let unreadable = TransactionRecord(
            kindRawValue: "income",
            amountCanonical: "not a number",
            currencyCode: "ZAR",
            dateISO: "2026-01-06",
            periodStartISO: "2026-01-01",
            periodEndISO: "2026-01-31",
            note: "written with an amount the reader cannot parse"
        )
        context.insert(unreadable)
        try context.save()

        let report = try report(context, in: january, today: "2026-01-15")

        #expect(report.receivedIncome == ["ZAR": Decimal(32000)], "the total counts only what parsed")
        #expect(report.receivedIncomeIsComplete == false)
        #expect(report.isComplete == false)
        #expect(report.gaps == [
            BudgetVersusActualGap(
                subject: .unreadableReceivedIncome,
                reason: "Received income leaves out 1 income row whose amount could not be read, so the total counts only the rows that could be read."
            )
        ], "the gap names the count and nothing else is reported missing")
    }

    /// A row whose kind does not parse cannot be known to be a receipt or an expense, so it is named
    /// as its own count rather than folded into the income rows or dropped in silence.
    @Test func aRowWhoseKindCannotBeReadIsNamedSeparately() throws {
        let context = try makeContainer().mainContext
        let january = try completePeriod(context)
        context.insert(TransactionRecord(
            kindRawValue: "somethingNewer",
            amountCanonical: "10.00",
            currencyCode: "ZAR",
            dateISO: "2026-01-06",
            periodStartISO: "2026-01-01",
            periodEndISO: "2026-01-31",
            note: "a kind this build does not know"
        ))
        try context.save()

        let report = try report(context, in: january, today: "2026-01-15")

        #expect(report.receivedIncomeIsComplete == false)
        #expect(report.gaps == [
            BudgetVersusActualGap(
                subject: .unreadableReceivedIncome,
                reason: "Received income leaves out 1 row whose kind could not be read, so the total counts only the rows that could be read."
            )
        ])
    }

    // MARK: An expense the reader cannot read leaves spending incomplete

    /// An expense row whose amount string does not parse is skipped by the reader. Without a flag and
    /// a gap the report shows a finished spending total that quietly leaves the row out, which is the
    /// same fault as an unreadable receipt: the figure looks complete and is not.
    @Test func anExpenseTheReaderCannotReadLeavesSpendingIncomplete() throws {
        let context = try makeContainer().mainContext
        let january = try completePeriod(context)
        context.insert(TransactionRecord(
            kindRawValue: "expense",
            amountCanonical: "not a number",
            currencyCode: "ZAR",
            dateISO: "2026-01-06",
            periodStartISO: "2026-01-01",
            periodEndISO: "2026-01-31",
            note: "written with an amount the reader cannot parse"
        ))
        try context.save()

        let report = try report(context, in: january, today: "2026-01-15")

        let housing = try #require(report.categories.first)
        #expect(report.categories.count == 1, "the row that does not read adds no category row")
        #expect(housing.actual == Decimal(9500), "the total counts only what parsed")
        #expect(report.spendingIsComplete == false)
        #expect(report.isComplete == false)
        #expect(report.gaps == [
            BudgetVersusActualGap(
                subject: .unreadableSpending,
                reason: "Spending leaves out 1 expense row whose amount could not be read, so the total counts only the rows that could be read."
            )
        ], "the gap names the count and nothing else is reported missing")
    }

    // MARK: Every gap has a section that shows it

    /// A gap subject no review section owns is a gap nobody sees: the report computes it, the review
    /// drops it, and the two disagree about what the period is missing. Adding a subject without
    /// giving it a home has to fail here rather than go quiet.
    @Test func everyGapSubjectIsOwnedByAReviewSection() throws {
        let owned = MonthlyReviewEngine.ownedSubjects
        #expect(Set(BudgetVersusActualGap.Subject.allCases) == owned)
    }

    // MARK: FIN-11

    /// FIN-11's rule: a contribution in a savings category the budget never planned is a saving, not
    /// a plan missed. The row stays in the comparison, so the rows still add up to the register, and
    /// its state is what says which kind of row it is. Without that state this fails: the row would
    /// read as `recordedWithoutPlan`, the same as overspending in a category nobody planned.
    @Test func aSavingsContributionIsARowThatSaysItIsASaving() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        try allocate(context, budgetID: budget.id, label: "Housing", value: "12000")
        try expectedIncome(context)
        let today = try date("2026-01-20")

        let before = try BudgetVersusActualEngine.report(period: january, today: today, in: context)

        let goal = try SavingsGoalManagement.createGoal(
            SavingsGoalDraft(name: "Emergency fund", targetAmountText: "20000", currencyCode: "ZAR"),
            in: context
        )
        let savingsCategory = try category(context, "Emergency fund")
        let contribution = SavingsGoalManagement.contributionDraft(
            goalID: goal.id,
            amount: try amount("5000"),
            date: try date("2026-01-10"),
            categoryID: savingsCategory.id
        )
        try TransactionManagement.create(contribution, accountingDay: 1, in: context)

        let after = try BudgetVersusActualEngine.report(period: january, today: today, in: context)

        // Every row the period already had is untouched, row for row, and the saving adds no gap.
        #expect(after.categories.filter { $0.categoryID != savingsCategory.id } == before.categories)
        #expect(after.gaps == before.gaps)

        // The contribution is a row of its own, and it says it is a saving.
        let row = try #require(after.categories.first { $0.categoryID == savingsCategory.id })
        #expect(row.state == .savedWithoutPlan)
        #expect(row.actual == 5000)
        #expect(row.planned == nil)
        #expect(row.opening == nil)
        #expect(row.closing == nil)
        #expect(row.overPlan == nil)

        // The rows still add up to the register's own total: keeping the row is what keeps that true.
        let actuals = try TransactionManagement.actuals(in: january, in: context)
        let rowTotal = after.categories.reduce(Decimal(0)) { $0 + $1.actual }
        #expect(rowTotal == actuals.expenses["ZAR"])

        // And the review's savings section reports the contribution, read from the register.
        let review = try MonthlyReviewEngine.review(period: january, today: today, in: context)
        let savings = try #require(review.sections.first { $0.kind == .savings })
        #expect(savings.state == .stated)
        #expect(savings.lines.contains { $0.title == "Emergency fund" && $0.actual == 5000 })
    }

    // MARK: - The screen's state handling (#84's screen)

    /// An empty period is not a page of zeros: the screen says there is nothing yet and lists the
    /// figures the period cannot produce.
    @Test func anEmptyPeriodSaysNothingIsPlannedOrRecordedAndNamesItsGaps() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")

        let model = BudgetVersusActualScreenModel(report: try report(context, in: january))

        #expect(model.state == .nothingToShow)
        #expect(!model.hasCategories)
        #expect(model.showsGaps, "a period with no plan and no record states what it cannot show")
        #expect(model.gapReasons.contains { $0.contains("No budget is open") })
    }

    /// A plan with nothing recorded is stated as exactly that, in words that keep the plan and the
    /// record apart.
    @Test func aPlanWithNothingRecordedIsStatedInWordsThatKeepTheTwoApart() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        try allocate(context, budgetID: budget.id, label: "Housing", value: "5000")

        let model = BudgetVersusActualScreenModel(report: try report(context, in: january))
        // Two steps on purpose: a #require nested inside a #require expands recursively, which the
        // compiler refuses.
        let stated = try #require(model.report)
        let row = try #require(stated.categories.first)

        #expect(model.state == .stated)
        #expect(model.hasCategories)
        #expect(row.planned == Decimal(5000))
        #expect(!row.hasRecordedMovements, "nothing is recorded, which is not the same as recording zero")
        #expect(BudgetVersusActualScreenModel.stateLabel(row.state) == "Planned, with nothing recorded.")
        #expect(model.completenessLine == "Some figures are incomplete. The reasons are listed at the end.")
    }

    /// A record past the plan reads as over the plan, and a period with every figure produced lists
    /// no gap at all: the two ends of the same screen.
    @Test func aRecordPastThePlanIsStatedAndACompletePeriodListsNoGap() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        try allocate(context, budgetID: budget.id, label: "Housing", value: "1000")
        try payment(context, amount: "1500", date: "2026-01-05", categoryLabel: "Housing")

        let row = try #require(try report(context, in: january).categories.first)
        #expect(row.overPlan == Decimal(500))
        #expect(row.closing == Decimal(-500))
        #expect(BudgetVersusActualScreenModel.stateLabel(row.state) == "Planned and recorded.")

        let completeContext = try makeContainer().mainContext
        let complete = try completePeriod(completeContext)
        let model = BudgetVersusActualScreenModel(report: try report(completeContext, in: complete))
        #expect(model.state == .stated)
        #expect(!model.showsGaps, "a period that produced every figure has nothing to list")
        #expect(model.completenessLine == "Every figure this period should produce was produced.")
    }

    /// A period that cannot be worked out is its own state, not an empty report.
    @Test func aPeriodThatCannotBeWorkedOutIsItsOwnState() throws {
        let model = BudgetVersusActualScreenModel(report: nil)
        #expect(model.state == .periodUnavailable)
        #expect(model.report == nil)
        #expect(!model.showsGaps)
    }

    /// A failure to read the figures is stated with its own reason. The accounting-day line belongs
    /// to the accounting day and nowhere else, or the screen blames the wrong thing.
    @Test func aFailedReadShowsItsOwnReasonAndNotTheAccountingDay() throws {
        let model = BudgetVersusActualScreenModel(loadFailure: "The store could not be read.")
        #expect(model.state == .readFailed("The store could not be read."))
        #expect(model.state != .periodUnavailable)
        #expect(model.report == nil)
        #expect(!model.showsGaps)
    }
}
