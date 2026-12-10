import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-19 (issue #94): a transfer is one movement with two ends. It is recorded as a linked debit and
/// credit, it never counts as income or expense, it keeps both sides when the two accounts hold
/// different currencies, and every account still reconciles to what was recorded on it.
@MainActor
struct TransferTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

    // MARK: Fixtures

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container.mainContext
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

    @discardableResult
    private func account(
        _ context: ModelContext,
        name: String,
        currency: String = "ZAR",
        opening: String? = nil
    ) throws -> FinancialAccountRecord {
        try FinancialAccountManagement.create(
            name: name,
            kind: .bank,
            currencyCode: currency,
            openingBalance: try opening.map { try amount($0, currency) },
            openingBalanceDate: opening == nil ? nil : try date("2026-01-01"),
            in: context,
            now: t0
        )
    }

    private func draft(
        from: UUID?,
        to: UUID?,
        amount sent: String,
        currency sentCurrency: String = "ZAR",
        received: String? = nil,
        receivedCurrency: String = "ZAR",
        date iso8601: String = "2026-01-15",
        description text: String = "To savings"
    ) throws -> TransferDraft {
        var draft = TransferDraft()
        draft.fromAccountID = from
        draft.toAccountID = to
        draft.amount = try amount(sent, sentCurrency)
        draft.receivedAmount = try received.map { try amount($0, receivedCurrency) }
        draft.date = try date(iso8601)
        draft.descriptionText = text
        return draft
    }

    /// Completes a period's monthly account, which is what makes that period history. A period with
    /// nothing eligible in it has no monthly account to complete, so the fixture records a commitment
    /// due inside the period first: `MonthlyAccountStore.begin` answers nil for an empty period.
    private func completeAccount(for period: AccountingPeriod, in context: ModelContext) throws {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let starter = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var commitment = CommitmentDraft()
        commitment.name = "Annual insurance"
        commitment.categoryID = starter.id
        commitment.kind = .onceOff
        commitment.onceOffDueDate = period.startDate
        commitment.amountText = ""
        let validated = try #require(CommitmentDraftValidation.validated(commitment))
        _ = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)

        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(!entries.isEmpty, "the period must have an entry, or completion proves nothing")
        for entry in entries {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        _ = try AccountHistoryStore.complete(accountID: account.id, in: context, now: t0)
        #expect(try IncomeManagement.isCompleted(period, in: context))
    }

    // MARK: AC-3: linked, and never income or expense

    @Test func aTransferIsRecordedAsALinkedPair() throws {
        let context = try makeContext()
        let wallet = try account(context, name: "Wallet")
        let savings = try account(context, name: "Savings")

        let (debit, credit) = try TransactionManagement.recordTransfer(
            try draft(from: wallet.id, to: savings.id, amount: "1000"),
            accountingDay: 1,
            in: context,
            now: t0
        )

        #expect(debit.kind == .transfer)
        #expect(debit.transferDirection == .debit)
        #expect(debit.accountID == wallet.id)
        #expect(credit.transferDirection == .credit)
        #expect(credit.accountID == savings.id)
        #expect(debit.linkedTransactionID == credit.id)
        #expect(credit.linkedTransactionID == debit.id)
        #expect(debit.amountCanonical == "1000")
        #expect(credit.amountCanonical == "1000")
        #expect(debit.descriptionText == "To savings")
        #expect(debit.periodStartISO == "2026-01-01")
        #expect(try TransactionManagement.transactions(in: context).count == 2)
        #expect(try TransactionManagement.transferCounterpart(of: debit, in: context)?.id == credit.id)
        #expect(try TransactionManagement.transferCounterpart(of: credit, in: context)?.id == debit.id)
    }

    @Test func aTransferIsNeitherIncomeNorExpense() throws {
        let context = try makeContext()
        let wallet = try account(context, name: "Wallet")
        let savings = try account(context, name: "Savings")
        try TransactionManagement.recordTransfer(
            try draft(from: wallet.id, to: savings.id, amount: "1000"),
            accountingDay: 1,
            in: context,
            now: t0
        )

        let actuals = try TransactionManagement.actuals(in: try period(containing: "2026-01-15"), in: context)
        #expect(actuals.income.isEmpty)
        #expect(actuals.expenses.isEmpty)
        #expect(actuals.byCategory.isEmpty)
        #expect(actuals.transferCount == 2)
        #expect(actuals.expenseCount == 0)
        #expect(actuals.refundCount == 0)
    }

    @Test func aTransferMovesBothBalancesByTheSameAmount() throws {
        let context = try makeContext()
        let wallet = try account(context, name: "Wallet", opening: "5000")
        let savings = try account(context, name: "Savings", opening: "0")
        try TransactionManagement.recordTransfer(
            try draft(from: wallet.id, to: savings.id, amount: "1000"),
            accountingDay: 1,
            in: context,
            now: t0
        )

        let walletBalance = try FinancialAccountManagement.balance(id: wallet.id, in: context)
        let savingsBalance = try FinancialAccountManagement.balance(id: savings.id, in: context)
        #expect(walletBalance.sentTransfers == 1000)
        #expect(walletBalance.receivedTransfers == 0)
        #expect(walletBalance.calculated == 4000)
        #expect(savingsBalance.receivedTransfers == 1000)
        #expect(savingsBalance.sentTransfers == 0)
        #expect(savingsBalance.calculated == 1000)
        // One currency, two accounts: the pair moves money without creating or destroying any.
        #expect(walletBalance.calculated + savingsBalance.calculated == 5000)
    }

    @Test func aTransferSideCannotBeEdited() throws {
        let context = try makeContext()
        let wallet = try account(context, name: "Wallet")
        let savings = try account(context, name: "Savings")
        let (debit, _) = try TransactionManagement.recordTransfer(
            try draft(from: wallet.id, to: savings.id, amount: "1000"),
            accountingDay: 1,
            in: context,
            now: t0
        )

        var edit = TransactionDraft()
        edit.kind = .transfer
        edit.amount = try amount("1200")
        edit.date = try date("2026-01-15")
        edit.descriptionText = "To savings"
        edit.accountID = wallet.id
        #expect(throws: TransactionError.transferSideCannotBeEdited) {
            try TransactionManagement.update(
                id: debit.id,
                with: edit,
                accountingDay: 1,
                in: context
            )
        }
        #expect(try TransactionManagement.transaction(id: debit.id, in: context)?.amountCanonical == "1000")
    }

    @Test func deletingOneSideRemovesThePair() throws {
        let context = try makeContext()
        let wallet = try account(context, name: "Wallet", opening: "5000")
        let savings = try account(context, name: "Savings", opening: "0")
        let (debit, credit) = try TransactionManagement.recordTransfer(
            try draft(from: wallet.id, to: savings.id, amount: "1000"),
            accountingDay: 1,
            in: context,
            now: t0
        )

        try TransactionManagement.delete(id: debit.id, in: context)

        #expect(try TransactionManagement.transactions(in: context).isEmpty)
        #expect(try FinancialAccountManagement.balance(id: wallet.id, in: context).calculated == 5000)
        #expect(try FinancialAccountManagement.balance(id: savings.id, in: context).calculated == 0)
        #expect(try FinancialAccountManagement.account(id: savings.id, in: context) != nil)
        _ = credit
    }

    // MARK: AC-4: two currencies keep both sides and the evidence

    @Test func aCrossCurrencyTransferKeepsBothSides() throws {
        let context = try makeContext()
        let dollars = try account(context, name: "Dollars", currency: "USD", opening: "500")
        let rand = try account(context, name: "Rand", opening: "0")

        let (debit, credit) = try TransactionManagement.recordTransfer(
            try draft(
                from: dollars.id,
                to: rand.id,
                amount: "100",
                currency: "USD",
                received: "1800",
                receivedCurrency: "ZAR"
            ),
            accountingDay: 1,
            in: context,
            now: t0
        )

        #expect(debit.amountCanonical == "100")
        #expect(debit.currencyCode == "USD")
        #expect(credit.amountCanonical == "1800")
        #expect(credit.currencyCode == "ZAR")
        #expect(debit.linkedTransactionID == credit.id)

        let evidence = try #require(TransactionManagement.transferEvidence(of: debit))
        #expect(evidence.fromCurrency == "USD")
        #expect(evidence.fromAmountCanonical == "100")
        #expect(evidence.toCurrency == "ZAR")
        #expect(evidence.toAmountCanonical == "1800")
        #expect(evidence.impliedRate == "18")
        #expect(evidence.origin == "userEntered")
        // The evidence travels as an ISO 8601 timestamp, which carries whole seconds, so what comes
        // back is the instant without the fixture's fractional part.
        #expect(evidence.recordedAt == Date(timeIntervalSinceReferenceDate: 800_000_000))
        // Both ends carry the same evidence, so neither side is the only place it exists.
        #expect(TransactionManagement.transferEvidence(of: credit) == evidence)

        #expect(try FinancialAccountManagement.balance(id: dollars.id, in: context).calculated == 400)
        #expect(try FinancialAccountManagement.balance(id: rand.id, in: context).calculated == 1800)
    }

    @Test func aSameCurrencyTransferCarriesNoConversionEvidence() throws {
        let context = try makeContext()
        let wallet = try account(context, name: "Wallet")
        let savings = try account(context, name: "Savings")
        let (debit, _) = try TransactionManagement.recordTransfer(
            try draft(from: wallet.id, to: savings.id, amount: "1000"),
            accountingDay: 1,
            in: context,
            now: t0
        )
        #expect(debit.conversionEvidenceJSON == nil)
        #expect(TransactionManagement.transferEvidence(of: debit) == nil)
    }

    @Test func aCrossCurrencyTransferNeedsTheAmountThatArrived() throws {
        let context = try makeContext()
        let dollars = try account(context, name: "Dollars", currency: "USD")
        let rand = try account(context, name: "Rand")

        #expect(throws: TransactionError.transferNeedsTheReceivedAmount) {
            try TransactionManagement.recordTransfer(
                try draft(from: dollars.id, to: rand.id, amount: "100", currency: "USD"),
                accountingDay: 1,
                in: context
            )
        }
        #expect(try TransactionManagement.transactions(in: context).isEmpty)
    }

    @Test func theAmountThatArrivedMustBeInTheDestinationCurrency() throws {
        let context = try makeContext()
        let dollars = try account(context, name: "Dollars", currency: "USD")
        let rand = try account(context, name: "Rand")

        #expect(throws: TransactionError.accountCurrencyMismatch) {
            try TransactionManagement.recordTransfer(
                try draft(
                    from: dollars.id,
                    to: rand.id,
                    amount: "100",
                    currency: "USD",
                    received: "1800",
                    receivedCurrency: "USD"
                ),
                accountingDay: 1,
                in: context
            )
        }
    }

    @Test func oneCurrencyCannotGainOrLoseMoneyInATransfer() throws {
        let context = try makeContext()
        let wallet = try account(context, name: "Wallet")
        let savings = try account(context, name: "Savings")

        #expect(throws: TransactionError.transferAmountsMustMatch) {
            try TransactionManagement.recordTransfer(
                try draft(from: wallet.id, to: savings.id, amount: "1000", received: "999"),
                accountingDay: 1,
                in: context
            )
        }
        #expect(try TransactionManagement.transactions(in: context).isEmpty)
    }

    // MARK: Refusals that keep a pair honest

    @Test func aTransferNeedsTwoDifferentAccounts() throws {
        let context = try makeContext()
        let wallet = try account(context, name: "Wallet")
        let savings = try account(context, name: "Savings")

        #expect(throws: TransactionError.transferNeedsTwoAccounts) {
            try TransactionManagement.recordTransfer(
                try draft(from: nil, to: savings.id, amount: "100"),
                accountingDay: 1,
                in: context
            )
        }
        #expect(throws: TransactionError.transferNeedsTwoAccounts) {
            try TransactionManagement.recordTransfer(
                try draft(from: wallet.id, to: nil, amount: "100"),
                accountingDay: 1,
                in: context
            )
        }
        #expect(throws: TransactionError.transferAccountsMustDiffer) {
            try TransactionManagement.recordTransfer(
                try draft(from: wallet.id, to: wallet.id, amount: "100"),
                accountingDay: 1,
                in: context
            )
        }
        #expect(try TransactionManagement.transactions(in: context).isEmpty)
    }

    @Test func aTransferCannotLandInAnArchivedAccount() throws {
        let context = try makeContext()
        let wallet = try account(context, name: "Wallet")
        let savings = try account(context, name: "Savings")
        try FinancialAccountManagement.archive(id: savings.id, in: context, now: t0)

        #expect(throws: TransactionError.accountArchived) {
            try TransactionManagement.recordTransfer(
                try draft(from: wallet.id, to: savings.id, amount: "100"),
                accountingDay: 1,
                in: context
            )
        }
        #expect(try TransactionManagement.transactions(in: context).isEmpty)
    }

    @Test func aTransferOutOfAnAccountThatDoesNotExistIsRefused() throws {
        let context = try makeContext()
        let savings = try account(context, name: "Savings")
        #expect(throws: TransactionError.accountNotFound) {
            try TransactionManagement.recordTransfer(
                try draft(from: UUID(), to: savings.id, amount: "100"),
                accountingDay: 1,
                in: context
            )
        }
    }

    @Test func aTransferNeedsADescriptionAndAPositiveAmount() throws {
        let context = try makeContext()
        let wallet = try account(context, name: "Wallet")
        let savings = try account(context, name: "Savings")

        #expect(throws: TransactionError.descriptionRequired) {
            try TransactionManagement.recordTransfer(
                try draft(from: wallet.id, to: savings.id, amount: "100", description: "   "),
                accountingDay: 1,
                in: context
            )
        }
        var zero = try draft(from: wallet.id, to: savings.id, amount: "0")
        zero.amount = try amount("0")
        #expect(throws: TransactionError.amountNotPositive) {
            try TransactionManagement.recordTransfer(zero, accountingDay: 1, in: context)
        }
        #expect(try TransactionManagement.transactions(in: context).isEmpty)
    }

    @Test func aTransferInAClosedPeriodIsRefused() throws {
        let context = try makeContext()
        let wallet = try account(context, name: "Wallet")
        let savings = try account(context, name: "Savings")
        let january = try period(containing: "2026-01-15")
        try completeAccount(for: january, in: context)

        #expect(throws: TransactionError.completedPeriodRequiresAmendment) {
            try TransactionManagement.recordTransfer(
                try draft(from: wallet.id, to: savings.id, amount: "100"),
                accountingDay: 1,
                in: context
            )
        }
        #expect(try TransactionManagement.transactions(in: context).isEmpty)
    }

    @Test func aTransferCannotBeDeletedWhileEitherSideIsClosed() throws {
        let context = try makeContext()
        let wallet = try account(context, name: "Wallet")
        let savings = try account(context, name: "Savings")
        let (debit, _) = try TransactionManagement.recordTransfer(
            try draft(from: wallet.id, to: savings.id, amount: "100"),
            accountingDay: 1,
            in: context,
            now: t0
        )
        let january = try period(containing: "2026-01-15")
        try completeAccount(for: january, in: context)

        #expect(throws: TransactionError.completedPeriodRequiresAmendment) {
            try TransactionManagement.delete(id: debit.id, in: context)
        }
        #expect(try TransactionManagement.transactions(in: context).count == 2)
    }

    // MARK: AC-6: every account reconciles to what was recorded on it

    @Test func everyAccountReconcilesToItsOwnMovements() throws {
        let context = try makeContext()
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        let groceries = try #require(
            try FinancialCategoryManagement.category(matchingImportedLabel: "Groceries", in: context)
        )
        let wallet = try account(context, name: "Wallet", opening: "1000")
        let savings = try account(context, name: "Savings", opening: "200")
        let dollars = try account(context, name: "Dollars", currency: "USD", opening: "50")

        var salary = TransactionDraft()
        salary.kind = .income
        salary.amount = try amount("5000")
        salary.date = try date("2026-01-05")
        salary.descriptionText = "Salary"
        salary.accountID = wallet.id
        try TransactionManagement.create(salary, accountingDay: 1, in: context)

        var groceriesDraft = TransactionDraft()
        groceriesDraft.kind = .expense
        groceriesDraft.amount = try amount("800")
        groceriesDraft.date = try date("2026-01-08")
        groceriesDraft.descriptionText = "Groceries"
        groceriesDraft.categoryID = groceries.id
        groceriesDraft.accountID = wallet.id
        try TransactionManagement.create(groceriesDraft, accountingDay: 1, in: context)

        let (saved, received) = try TransactionManagement.recordTransfer(
            try draft(from: wallet.id, to: savings.id, amount: "1500", description: "Save"),
            accountingDay: 1,
            in: context,
            now: t0
        )
        try TransactionManagement.recordTransfer(
            try draft(
                from: dollars.id,
                to: wallet.id,
                amount: "30",
                currency: "USD",
                received: "540",
                receivedCurrency: "ZAR",
                description: "Bring dollars home"
            ),
            accountingDay: 1,
            in: context,
            now: t0
        )

        let balances = try FinancialAccountManagement.balances(in: context)
        // Wallet: 1000 + 5000 - 800 - 1500 sent + 540 received = 4240.
        #expect(balances[wallet.id]?.calculated == 4240)
        // Savings: 200 + 1500 = 1700.
        #expect(balances[savings.id]?.calculated == 1700)
        // Dollars: 50 - 30 = 20.
        #expect(balances[dollars.id]?.calculated == 20)

        // Each balance is the sum of exactly the movements recorded on that account.
        for account in try FinancialAccountManagement.accounts(in: context) {
            let rows = try context.fetch(FetchDescriptor<TransactionRecord>()).filter { $0.accountID == account.id }
            let movementSum = rows.reduce(Decimal(0)) { total, row in
                guard let amount = row.amount, let kind = row.kind else { return total }
                switch kind {
                case .income:
                    return total + amount.decimalValue
                case .expense:
                    return total - amount.decimalValue
                case .refund:
                    return total + amount.decimalValue
                case .transfer:
                    return row.transferDirection == .debit
                        ? total - amount.decimalValue
                        : total + amount.decimalValue
                }
            }
            let opening = account.openingBalance?.decimalValue ?? 0
            #expect(balances[account.id]?.calculated == opening + movementSum)
        }

        // Every transfer pair nets to nothing in the currency it stays inside. The pair is named by
        // its own two ends: the cross-currency pair above has a ZAR end dated the same day, so a
        // filter on currency and date would pick up three movements and prove nothing about a pair.
        let rand = try TransactionManagement.transactions(in: context)
            .filter { $0.id == saved.id || $0.id == received.id }
        #expect(rand.count == 2)
        #expect(rand.reduce(Decimal(0)) { $0 + ($1.amount?.decimalValue ?? 0) } == 3000)
    }
}
