import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-08 (issue #83): reconciliation between what the register recorded and what the commitments
/// scheduled. One group of tests per acceptance criterion, in the issue's order, each written to fail
/// if the rule it names stops holding rather than if a message changes.
@MainActor
struct CommitmentReconciliationTests {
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

    private func category(_ context: ModelContext, _ label: String) throws -> FinancialCategoryRecord {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return try #require(try FinancialCategoryManagement.category(matchingImportedLabel: label, in: context))
    }

    /// The Phase 1 starter category a commitment is created against. A commitment draft takes a
    /// `CategoryRecord`, which is a different record from the financial category a transaction takes
    /// (FIN-02 section 5.3), and this is the helper the FIN-06 capacity tests use.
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
        let starter = try starterCategory(context)
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = starter.id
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

    /// A payment recorded the way the register records one: through the validation the app uses.
    @discardableResult
    private func payment(
        _ context: ModelContext,
        toward commitment: CommitmentRecord? = nil,
        amount value: String = "9500",
        currency: String = "ZAR",
        date iso8601: String = "2026-01-02",
        accountID: UUID? = nil,
        categoryLabel: String = "Housing",
        confirmDuplicate: Bool = false
    ) throws -> TransactionRecord {
        var draft = TransactionDraft()
        draft.kind = .expense
        draft.amount = try amount(value, currency)
        draft.date = try date(iso8601)
        draft.descriptionText = "Payment"
        draft.categoryID = try category(context, categoryLabel).id
        draft.accountID = accountID
        draft.linkedCommitmentID = commitment?.id
        return try TransactionManagement.create(
            draft,
            confirmDuplicate: confirmDuplicate,
            accountingDay: 1,
            in: context
        )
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

    private func account(
        _ context: ModelContext,
        _ name: String,
        currency: String = "ZAR"
    ) throws -> FinancialAccountRecord {
        try FinancialAccountManagement.create(name: name, kind: .bank, currencyCode: currency, in: context)
    }

    private func reconciled(
        _ context: ModelContext,
        _ record: CommitmentRecord,
        in period: AccountingPeriod,
        today: String = "2026-01-31"
    ) throws -> CommitmentReconciliation {
        try #require(try CommitmentReconciliationEngine.reconciliation(
            commitmentID: record.id,
            period: period,
            today: try date(today),
            in: context
        ))
    }

    // MARK: AC-1: one payment creates one actual financial impact

    @Test func aPaymentCountsOnceAsSpendingAndNeverAsCapacity() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        let before = try BudgetManagement.summary(budgetID: budget.id, in: context)

        try payment(context, toward: rent, amount: "9500")

        // Spending: counted once, in the period the movement is dated in.
        let actuals = try TransactionManagement.actuals(in: january, in: context)
        #expect(actuals.expenses == ["ZAR": Decimal(9500)])
        #expect(actuals.expenseCount == 1)
        #expect(actuals.income.isEmpty)

        // Capacity: the obligation is counted once and a payment never deducts it twice (rule 4.8).
        let after = try BudgetManagement.summary(budgetID: budget.id, in: context)
        #expect(after.committedObligations == before.committedObligations)
        #expect(after.unallocated == before.unallocated)

        let line = try reconciled(context, rent, in: january)
        #expect(line.payments.count == 1)
        #expect(line.paidTotal == Decimal(9500))
        #expect(line.outstanding == Decimal(0))
        #expect(line.state == .paid)
        #expect(line.isFullyReconciled)
    }

    // MARK: AC-2: partial payments reduce the outstanding obligation by the correct amount

    @Test func aPartialPaymentReducesOutstandingByWhatWasPaid() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        let january = try period(containing: "2026-01-15")

        try payment(context, toward: rent, amount: "4000")

        let line = try reconciled(context, rent, in: january)
        #expect(line.scheduledTotal == Decimal(9500))
        #expect(line.paidTotal == Decimal(4000))
        #expect(line.outstanding == Decimal(5500))
        #expect(line.overpaid == Decimal(0))
        #expect(line.state == .partiallyPaid)
    }

    @Test func aWeeklyCommitmentIsMeasuredAgainstThePeriodsTotal() throws {
        let context = try makeContainer().mainContext
        // Five Fridays in January 2026: 2, 9, 16, 23 and 30, which is contract C3's R200 x 5.
        let cleaner = try commitment(
            context,
            name: "Cleaner",
            frequency: .weekly,
            firstDue: "2026-01-02",
            amountText: "200.00"
        )
        let january = try period(containing: "2026-01-15")

        try payment(context, toward: cleaner, amount: "200", date: "2026-01-02")

        let partly = try reconciled(context, cleaner, in: january)
        #expect(partly.occurrenceCount == 5)
        #expect(partly.scheduledTotal == Decimal(1000))
        #expect(partly.paidTotal == Decimal(200))
        #expect(partly.outstanding == Decimal(800))
        #expect(partly.state == .partiallyPaid, "one week of five is not the period paid")

        try payment(context, toward: cleaner, amount: "800", date: "2026-01-30")

        let settled = try reconciled(context, cleaner, in: january)
        #expect(settled.paidTotal == Decimal(1000))
        #expect(settled.outstanding == Decimal(0))
        #expect(settled.state == .paid)
    }

    @Test func anOverpaymentIsStatedAsMoreThanWasScheduled() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        let january = try period(containing: "2026-01-15")

        try payment(context, toward: rent, amount: "12000")

        let line = try reconciled(context, rent, in: january)
        #expect(line.paidTotal == Decimal(12000))
        #expect(line.outstanding == Decimal(0), "outstanding never goes below zero")
        #expect(line.overpaid == Decimal(2500))
        #expect(line.state == .paid)
    }

    @Test func theLinkSettlesTheObligationAndNotTheDayOfThePayment() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        let january = try period(containing: "2026-01-15")

        // The occurrence is the 1st and the payment is the 28th: the link is what settles it.
        try payment(context, toward: rent, amount: "9500", date: "2026-01-28")

        let line = try reconciled(context, rent, in: january)
        #expect(line.state == .paid)
        #expect(line.outstanding == Decimal(0))
    }

    // MARK: AC-3: refunds offset the appropriate actual expense

    @Test func aRefundPutsBackWhatThePaymentSettled() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        let january = try period(containing: "2026-01-15")

        let paid = try payment(context, toward: rent, amount: "9500")
        try refund(context, of: paid, amount: "4000", date: "2026-01-20")

        let line = try reconciled(context, rent, in: january)
        #expect(line.payments.count == 1)
        #expect(line.payments.first?.refundedAmount == Decimal(4000))
        #expect(line.payments.first?.settledAmount == Decimal(5500))
        #expect(line.paidTotal == Decimal(5500))
        #expect(line.outstanding == Decimal(4000))
        #expect(line.state == .partiallyPaid)

        // The refund is never income, and the expense it offsets is what it reduces.
        let actuals = try TransactionManagement.actuals(in: january, in: context)
        #expect(actuals.income.isEmpty)
        #expect(actuals.expenses == ["ZAR": Decimal(5500)])
        #expect(actuals.refundCount == 1)
    }

    @Test func aRefundDatedInALaterPeriodStillReducesThePaymentItNames() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        let january = try period(containing: "2026-01-15")

        let paid = try payment(context, toward: rent, amount: "9500", date: "2026-01-02")
        try refund(context, of: paid, amount: "4000", date: "2026-02-10")

        let line = try reconciled(context, rent, in: january)
        #expect(line.paidTotal == Decimal(5500), "the refund names the payment, so it settles less")
        #expect(line.outstanding == Decimal(4000))
        #expect(line.state == .partiallyPaid)
    }

    @Test func aRefundOfAnUnlinkedExpenseLeavesTheObligationAlone() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        let january = try period(containing: "2026-01-15")

        try payment(context, toward: rent, amount: "9500")
        let shopping = try payment(context, amount: "500", date: "2026-01-05", categoryLabel: "Groceries")
        try refund(context, of: shopping, amount: "500", date: "2026-01-06")

        let line = try reconciled(context, rent, in: january)
        #expect(line.paidTotal == Decimal(9500))
        #expect(line.outstanding == Decimal(0))
        #expect(line.state == .paid)
    }

    // MARK: AC-4: internal transfers do not inflate income or expenditure

    @Test func anInternalTransferLeavesIncomeAndExpenditureAlone() throws {
        let context = try makeContainer().mainContext
        let bank = try account(context, "Bank")
        let savings = try account(context, "Savings")
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        let january = try period(containing: "2026-01-15")

        var income = TransactionDraft()
        income.kind = .income
        income.amount = try amount("32000")
        income.date = try date("2026-01-01")
        income.descriptionText = "Salary"
        income.accountID = bank.id
        try TransactionManagement.create(income, accountingDay: 1, in: context)

        try payment(context, toward: rent, amount: "9500", accountID: bank.id)

        var transfer = TransferDraft()
        transfer.fromAccountID = bank.id
        transfer.toAccountID = savings.id
        transfer.amount = try amount("5000")
        transfer.date = try date("2026-01-10")
        transfer.descriptionText = "Move to savings"
        try TransactionManagement.recordTransfer(transfer, accountingDay: 1, in: context)

        let actuals = try TransactionManagement.actuals(in: january, in: context)
        #expect(actuals.income == ["ZAR": Decimal(32000)])
        #expect(actuals.expenses == ["ZAR": Decimal(9500)])
        // One recorded transfer is two records, one per leg, and both are excluded from the totals.
        #expect(actuals.transferCount == 2, "one recorded transfer, two legs, excluded from both income and expenditure")

        // The transfer never becomes a payment toward a commitment.
        let line = try reconciled(context, rent, in: january)
        #expect(line.paidTotal == Decimal(9500))
        #expect(line.payments.count == 1)
    }

    // MARK: AC-5: credit-card purchase and repayment counted once (contract C5)

    @Test func aCardPurchaseAndItsRepaymentCountThePurchaseOnce() throws {
        let context = try makeContainer().mainContext
        let bank = try account(context, "Bank")
        let card = try account(context, "Card")
        let january = try period(containing: "2026-01-15")

        // The purchase is the expense, held against the card account.
        try payment(context, amount: "1200", date: "2026-01-05", accountID: card.id, categoryLabel: "Groceries")

        // The repayment is a transfer: it moves money, it is not spending.
        var repayment = TransferDraft()
        repayment.fromAccountID = bank.id
        repayment.toAccountID = card.id
        repayment.amount = try amount("1200")
        repayment.date = try date("2026-01-20")
        repayment.descriptionText = "Card repayment"
        try TransactionManagement.recordTransfer(repayment, accountingDay: 1, in: context)

        let actuals = try TransactionManagement.actuals(in: january, in: context)
        #expect(actuals.expenses == ["ZAR": Decimal(1200)], "the purchase is counted once")
        #expect(actuals.expenseCount == 1)
        #expect(actuals.income.isEmpty, "a repayment is not income")

        let cardBalance = try FinancialAccountManagement.balance(id: card.id, in: context)
        #expect(cardBalance.calculated == Decimal(0), "bought 1200 and repaid 1200")
        let bankBalance = try FinancialAccountManagement.balance(id: bank.id, in: context)
        #expect(bankBalance.calculated == Decimal(-1200))
    }

    @Test func aRepaymentInALaterPeriodDoesNotCountAgain() throws {
        let context = try makeContainer().mainContext
        let bank = try account(context, "Bank")
        let card = try account(context, "Card")
        let january = try period(containing: "2026-01-15")
        let february = try period(containing: "2026-02-15")

        try payment(context, amount: "1200", date: "2026-01-28", accountID: card.id, categoryLabel: "Groceries")

        var repayment = TransferDraft()
        repayment.fromAccountID = bank.id
        repayment.toAccountID = card.id
        repayment.amount = try amount("1200")
        repayment.date = try date("2026-02-05")
        repayment.descriptionText = "Card repayment"
        try TransactionManagement.recordTransfer(repayment, accountingDay: 1, in: context)

        #expect(try TransactionManagement.actuals(in: january, in: context).expenses == ["ZAR": Decimal(1200)])
        let februaryActuals = try TransactionManagement.actuals(in: february, in: context)
        #expect(februaryActuals.expenses.isEmpty, "each period counts its own records, and this one holds a transfer")
        // The repayment is one recorded transfer: two legs, and neither is expenditure.
        #expect(februaryActuals.transferCount == 2, "one recorded transfer, two legs, excluded from both income and expenditure")
    }

    // MARK: AC-6: duplicate warnings preserve user control

    @Test func aPossibleDuplicateIsFlaggedAndKeptWhenTheUserConfirmsIt() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        let january = try period(containing: "2026-01-15")

        let first = try payment(context, toward: rent, amount: "9500")

        #expect(throws: TransactionError.possibleDuplicate(existingIDs: [first.id])) {
            try payment(context, toward: rent, amount: "9500")
        }
        #expect(try TransactionManagement.transactions(in: january, in: context).count == 1, "nothing is written on a warning")

        let second = try payment(context, toward: rent, amount: "9500", confirmDuplicate: true)
        #expect(second.id != first.id)
        #expect(try TransactionManagement.transactions(in: january, in: context).count == 2, "both are kept")

        // Nothing is merged or discarded: both are the user's records, and the reconciliation says so.
        let line = try reconciled(context, rent, in: january)
        #expect(line.payments.count == 2)
        #expect(line.paidTotal == Decimal(19000))
        #expect(line.overpaid == Decimal(9500))
    }

    // MARK: AC-7: reconciliation in one currency and across currencies

    @Test func aPaymentInAnotherCurrencyIsReportedAndNeverConverted() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        let january = try period(containing: "2026-01-15")

        try payment(context, toward: rent, amount: "100", currency: "EUR")

        let line = try reconciled(context, rent, in: january)
        #expect(line.paidTotal == Decimal(0), "no rate is invented for money the user recorded")
        #expect(line.outstanding == Decimal(9500))
        #expect(line.state == .due)
        #expect(line.unreconciled.count == 1)
        #expect(line.unreconciled.first?.reason == .recordedInAnotherCurrency)
        #expect(line.unreconciled.first?.amount.currencyCode == "EUR")
        #expect(line.isFullyReconciled == false)

        // It is still spending in its own currency: the gap is in the reconciliation, not the actuals.
        #expect(try TransactionManagement.actuals(in: january, in: context).expenses == ["EUR": Decimal(100)])
    }

    @Test func aMultiCurrencyTransferTouchesNoCommitment() throws {
        let context = try makeContainer().mainContext
        let rands = try account(context, "Rand account", currency: "ZAR")
        let euros = try account(context, "Euro account", currency: "EUR")
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01", amountText: "9500.00")
        let january = try period(containing: "2026-01-15")

        var transfer = TransferDraft()
        transfer.fromAccountID = rands.id
        transfer.toAccountID = euros.id
        transfer.amount = try amount("1000", "ZAR")
        transfer.receivedAmount = try amount("50", "EUR")
        transfer.date = try date("2026-01-10")
        transfer.descriptionText = "Move money abroad"
        try TransactionManagement.recordTransfer(transfer, accountingDay: 1, in: context)

        let line = try reconciled(context, rent, in: january)
        #expect(line.paidTotal == Decimal(0))
        #expect(line.outstanding == Decimal(9500))
        #expect(line.isFullyReconciled)

        let actuals = try TransactionManagement.actuals(in: january, in: context)
        #expect(actuals.income.isEmpty)
        #expect(actuals.expenses.isEmpty)
        // One recorded transfer is two legs, and a cross-currency pair is still excluded from both totals.
        #expect(actuals.transferCount == 2, "one recorded transfer, two legs, excluded from both income and expenditure")
    }

    @Test func aCommitmentWithNoAmountReportsItsPaymentsAsUnreconciled() throws {
        let context = try makeContainer().mainContext
        let school = try commitment(
            context,
            name: "School run",
            firstDue: "2026-01-05",
            amountText: "",
            currencyCode: nil
        )
        let january = try period(containing: "2026-01-15")

        try payment(context, toward: school, amount: "500", date: "2026-01-06", categoryLabel: "Groceries")

        let line = try reconciled(context, school, in: january)
        #expect(line.scheduledAmount == nil)
        #expect(line.scheduledTotal == nil)
        #expect(line.outstanding == nil, "unknown is not zero")
        #expect(line.paidTotal == Decimal(0))
        #expect(line.unreconciled.first?.reason == .commitmentHasNoAmount)
    }
}
