import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-19 (issue #94): the accounts the user sets up by hand, the balance each one reports as a
/// calculation, and what happens to an account that already has history. Nothing here involves a
/// bank connection, and no test may imply one.
@MainActor
struct FinancialAccountTests {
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

    @discardableResult
    private func account(
        _ context: ModelContext,
        name: String = "Wallet",
        kind: FinancialAccountKind = .cash,
        currency: String = "ZAR",
        opening: String? = nil,
        openingDate: String? = nil
    ) throws -> FinancialAccountRecord {
        // A date with no balance is a refusal, not a default: a date only means something as the
        // date of a figure. So the date is passed only when a balance is, and the first of the
        // month is what a test that does not care which date gets.
        try FinancialAccountManagement.create(
            name: name,
            kind: kind,
            currencyCode: currency,
            openingBalance: try opening.map { try amount($0, currency) },
            openingBalanceDate: opening == nil ? nil : try date(openingDate ?? "2026-01-01"),
            in: context,
            now: t0
        )
    }

    private func category(_ context: ModelContext) throws -> FinancialCategoryRecord {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return try #require(try FinancialCategoryManagement.category(matchingImportedLabel: "Groceries", in: context))
    }

    private func movement(
        _ context: ModelContext,
        kind: TransactionKind,
        amount value: String,
        currency: String = "ZAR",
        date iso8601: String = "2026-01-10",
        accountID: UUID?,
        categoryID: UUID? = nil,
        description text: String = "A movement"
    ) throws -> TransactionRecord {
        var draft = TransactionDraft()
        draft.kind = kind
        draft.amount = try amount(value, currency)
        draft.date = try date(iso8601)
        draft.descriptionText = text
        draft.categoryID = categoryID
        draft.accountID = accountID
        return try TransactionManagement.create(draft, accountingDay: 1, in: context)
    }

    // MARK: AC-1: accounts are set up by hand

    @Test func anAccountIsCreatedFromWhatTheUserTypes() throws {
        let context = try makeContext()
        let wallet = try account(context, name: "  Wallet  ", kind: .cash, opening: "1250.00")

        #expect(wallet.name == "Wallet")
        #expect(wallet.kind == .cash)
        #expect(wallet.currencyCode == "ZAR")
        #expect(wallet.openingBalanceCanonical == "1250")
        #expect(wallet.openingBalanceDateISO == "2026-01-01")
        #expect(wallet.isArchived == false)
        #expect(wallet.createdAt == t0)
        #expect(try FinancialAccountManagement.active(in: context).map(\.id) == [wallet.id])
    }

    @Test func anAccountWithNoOpeningBalanceHasNoFigureAtAll() throws {
        let context = try makeContext()
        let wallet = try account(context, opening: nil, openingDate: nil)
        let balance = try FinancialAccountManagement.balance(id: wallet.id, in: context)

        #expect(balance.hasOpeningBalance == false)
        #expect(balance.hasNothingToShow)
        #expect(balance.calculated == 0)
        #expect(balance.countedTransactions == 0)
    }

    @Test func anAccountNeedsAName() throws {
        let context = try makeContext()
        #expect(throws: FinancialAccountError.nameRequired) {
            try FinancialAccountManagement.create(name: "   ", kind: .cash, currencyCode: "ZAR", in: context)
        }
        #expect(throws: FinancialAccountError.nameTooLong(max: FinancialAccountRules.nameLimit)) {
            try FinancialAccountManagement.create(
                name: String(repeating: "a", count: FinancialAccountRules.nameLimit + 1),
                kind: .cash,
                currencyCode: "ZAR",
                in: context
            )
        }
        #expect(try FinancialAccountManagement.accounts(in: context).isEmpty)
    }

    @Test func twoAccountsCannotShareAName() throws {
        let context = try makeContext()
        let wallet = try account(context, name: "Wallet")
        #expect(throws: FinancialAccountError.duplicateName("wallet")) {
            try account(context, name: "wallet")
        }
        // Its own name is not a clash, which is what makes renaming to a different case possible.
        try FinancialAccountManagement.rename(id: wallet.id, to: "WALLET", in: context, now: t0)
        #expect(try FinancialAccountManagement.account(id: wallet.id, in: context)?.name == "WALLET")
    }

    @Test func anAccountHoldsACurrencyTheAppSupports() throws {
        let context = try makeContext()
        #expect(throws: FinancialAccountError.unsupportedCurrency("XYZ")) {
            try FinancialAccountManagement.create(name: "Wallet", kind: .cash, currencyCode: "XYZ", in: context)
        }
        let dollars = try account(context, name: "Dollars", currency: "USD")
        #expect(dollars.currencyCode == "USD")
    }

    @Test func anOpeningBalanceAndItsDateTravelTogether() throws {
        let context = try makeContext()
        #expect(throws: FinancialAccountError.openingBalanceNeedsADate) {
            try FinancialAccountManagement.create(
                name: "Wallet",
                kind: .cash,
                currencyCode: "ZAR",
                openingBalance: try amount("100"),
                in: context
            )
        }
        #expect(throws: FinancialAccountError.openingBalanceDateWithoutBalance) {
            try FinancialAccountManagement.create(
                name: "Wallet",
                kind: .cash,
                currencyCode: "ZAR",
                openingBalanceDate: try date("2026-01-01"),
                in: context
            )
        }
        #expect(try FinancialAccountManagement.accounts(in: context).isEmpty)
    }

    @Test func anOpeningBalanceMustBeInTheAccountsCurrency() throws {
        let context = try makeContext()
        #expect(throws: FinancialAccountError.unsupportedCurrency("USD")) {
            try FinancialAccountManagement.create(
                name: "Wallet",
                kind: .cash,
                currencyCode: "ZAR",
                openingBalance: try amount("100", "USD"),
                openingBalanceDate: try date("2026-01-01"),
                in: context
            )
        }
    }

    @Test func anOpeningBalanceCanBeCorrectedOrCleared() throws {
        let context = try makeContext()
        let wallet = try account(context, opening: "1000")

        try FinancialAccountManagement.setOpeningBalance(
            id: wallet.id,
            amount: try amount("1200"),
            date: try date("2026-01-05"),
            in: context,
            now: t0
        )
        #expect(try FinancialAccountManagement.balance(id: wallet.id, in: context).calculated == 1200)

        try FinancialAccountManagement.setOpeningBalance(
            id: wallet.id,
            amount: nil,
            date: nil,
            in: context,
            now: t0
        )
        let cleared = try #require(try FinancialAccountManagement.account(id: wallet.id, in: context))
        #expect(cleared.openingBalanceCanonical == nil)
        #expect(cleared.openingBalanceDateISO == nil)
    }

    // MARK: AC-2: the balance is a calculation, and it says so

    @Test func aBalanceAddsWhatWasRecordedOnTheAccount() throws {
        let context = try makeContext()
        let groceries = try category(context)
        let wallet = try account(context, opening: "1000")

        try movement(context, kind: .income, amount: "5000", accountID: wallet.id, description: "Salary")
        try movement(context, kind: .expense, amount: "1200", accountID: wallet.id, categoryID: groceries.id)
        let refunded = try movement(
            context,
            kind: .expense,
            amount: "300",
            accountID: wallet.id,
            categoryID: groceries.id,
            description: "Coat"
        )
        var refundDraft = TransactionDraft()
        refundDraft.kind = .refund
        refundDraft.amount = try amount("200")
        refundDraft.date = try date("2026-01-12")
        refundDraft.descriptionText = "Coat refund"
        refundDraft.categoryID = groceries.id
        refundDraft.accountID = wallet.id
        refundDraft.refundedTransactionID = refunded.id
        try TransactionManagement.create(refundDraft, accountingDay: 1, in: context)

        let balance = try FinancialAccountManagement.balance(id: wallet.id, in: context)
        // 1000 opening + 5000 income - (1200 + 300 - 200 refunded) = 4700.
        #expect(balance.openingBalance == 1000)
        #expect(balance.recordedIncome == 5000)
        #expect(balance.recordedExpenses == 1300)
        #expect(balance.calculated == 4700)
        #expect(balance.countedTransactions == 4)
        #expect(balance.hasOpeningBalance)
    }

    @Test func aBalanceIsPerAccountAndPerCurrency() throws {
        let context = try makeContext()
        let rand = try account(context, name: "Rand", opening: "500")
        let dollars = try account(context, name: "Dollars", currency: "USD", opening: "80")

        try movement(context, kind: .income, amount: "200", accountID: rand.id, description: "Gift")
        try movement(context, kind: .income, amount: "20", currency: "USD", accountID: dollars.id, description: "Gift")

        let balances = try FinancialAccountManagement.balances(in: context)
        #expect(balances[rand.id]?.calculated == 700)
        #expect(balances[rand.id]?.currencyCode == "ZAR")
        #expect(balances[dollars.id]?.calculated == 100)
        #expect(balances[dollars.id]?.currencyCode == "USD")
    }

    @Test func aMovementDatedBeforeTheOpeningBalanceIsLeftOutOfIt() throws {
        let context = try makeContext()
        let groceries = try category(context)
        let wallet = try account(context, opening: "2000", openingDate: "2026-02-01")
        try movement(
            context,
            kind: .expense,
            amount: "450",
            date: "2026-01-10",
            accountID: wallet.id,
            categoryID: groceries.id
        )

        let balance = try FinancialAccountManagement.balance(id: wallet.id, in: context)
        #expect(balance.calculated == 2000)
        #expect(balance.recordedExpenses == 0)
        #expect(balance.movementsBeforeOpeningBalance == 1)
        #expect(balance.countedTransactions == 0)
    }

    @Test func aMovementWithoutAnAccountIsStillAllowed() throws {
        let context = try makeContext()
        let groceries = try category(context)
        let loose = try movement(context, kind: .expense, amount: "80", accountID: nil, categoryID: groceries.id)
        #expect(loose.accountID == nil)
        #expect(try TransactionManagement.transactions(in: context).count == 1)
    }

    @Test func aMovementCannotJoinAnAccountInAnotherCurrency() throws {
        let context = try makeContext()
        let dollars = try account(context, name: "Dollars", currency: "USD")
        #expect(throws: TransactionError.accountCurrencyMismatch) {
            try movement(context, kind: .income, amount: "100", accountID: dollars.id, description: "Gift")
        }
        #expect(try TransactionManagement.transactions(in: context).isEmpty)
    }

    @Test func aMovementCannotJoinAnAccountThatDoesNotExist() throws {
        let context = try makeContext()
        #expect(throws: TransactionError.accountNotFound) {
            try movement(context, kind: .income, amount: "100", accountID: UUID(), description: "Gift")
        }
    }

    // MARK: AC-5: an account with history is archived, never deleted

    @Test func anAccountWithRecordedMovementsCannotBeDeleted() throws {
        let context = try makeContext()
        let wallet = try account(context, opening: "1000")
        try movement(context, kind: .income, amount: "500", accountID: wallet.id, description: "Gift")

        #expect(throws: FinancialAccountError.accountInUse(count: 1)) {
            try FinancialAccountManagement.delete(id: wallet.id, in: context)
        }
        #expect(try FinancialAccountManagement.account(id: wallet.id, in: context) != nil)
    }

    @Test func anEmptyAccountCanBeDeleted() throws {
        let context = try makeContext()
        let wallet = try account(context)
        try FinancialAccountManagement.delete(id: wallet.id, in: context)
        #expect(try FinancialAccountManagement.account(id: wallet.id, in: context) == nil)
    }

    @Test func archivingKeepsTheAccountAndItsHistory() throws {
        let context = try makeContext()
        let wallet = try account(context, opening: "1000")
        let salary = try movement(context, kind: .income, amount: "500", accountID: wallet.id, description: "Salary")

        try FinancialAccountManagement.archive(id: wallet.id, in: context, now: t0)

        let archived = try #require(try FinancialAccountManagement.account(id: wallet.id, in: context))
        #expect(archived.isArchived)
        #expect(try FinancialAccountManagement.active(in: context).isEmpty)
        #expect(try FinancialAccountManagement.accounts(in: context).count == 1)
        // The history is untouched: the movement keeps its account and the balance still adds up.
        #expect(try TransactionManagement.transaction(id: salary.id, in: context)?.accountID == wallet.id)
        #expect(try FinancialAccountManagement.balance(id: wallet.id, in: context).calculated == 1500)

        try FinancialAccountManagement.restore(id: wallet.id, in: context, now: t0)
        #expect(try FinancialAccountManagement.active(in: context).map(\.id) == [wallet.id])
    }

    @Test func anArchivedAccountCannotTakeANewMovement() throws {
        let context = try makeContext()
        let wallet = try account(context)
        try FinancialAccountManagement.archive(id: wallet.id, in: context, now: t0)

        #expect(throws: TransactionError.accountArchived) {
            try movement(context, kind: .income, amount: "100", accountID: wallet.id, description: "Gift")
        }
        #expect(try TransactionManagement.transactions(in: context).isEmpty)
    }

    /// An archived account keeps its name, so restoring it can never land on a name already in use,
    /// and the history it carries is never renamed out from under itself.
    @Test func anArchivedAccountsNameStaysReserved() throws {
        let context = try makeContext()
        let wallet = try account(context, name: "Wallet")
        try FinancialAccountManagement.archive(id: wallet.id, in: context, now: t0)

        #expect(throws: FinancialAccountError.duplicateName("Wallet")) {
            try account(context, name: "Wallet")
        }
        try FinancialAccountManagement.restore(id: wallet.id, in: context, now: t0)
        #expect(try FinancialAccountManagement.account(id: wallet.id, in: context)?.isArchived == false)
    }
}
