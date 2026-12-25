import SwiftData
import SwiftUI

/// The register's reads and the formatting they feed (#394). Split out of
/// `TransactionsView.swift`. Each read keeps its outcome in a `LoadState`, so a failure is shown
/// as a failure instead of an empty register (#393). These are the same members, moved.
extension TransactionsView {
    // MARK: Derived values

    var currentPeriod: AccountingPeriod? {
        guard let anchored = IncomeDates.civil(from: anchorDate) else { return nil }
        return try? TransactionRules.period(containing: anchored, accountingDay: accountingDay)
    }

    var periodIsCompleted: Bool {
        guard let period = currentPeriod else { return false }
        return (try? IncomeManagement.isCompleted(period, in: modelContext)) ?? false
    }

    var isShowingTheCurrentPeriod: Bool {
        guard let today = IncomeDates.civil(from: .now),
              let todayPeriod = try? TransactionRules.period(containing: today, accountingDay: accountingDay) else {
            return true
        }
        return todayPeriod == currentPeriod
    }

    var periodAmendments: [TransactionAmendmentRecord] {
        guard let period = currentPeriod else { return [] }
        return allAmendments.filter {
            $0.periodStartISO == period.startDate.iso8601 && $0.periodEndISO == period.endDate.iso8601
        }
    }

    func step(backwards: Bool) {
        guard let period = currentPeriod else { return }
        do {
            let target = backwards
                ? try AccountingCalendarEngine.previousPeriod(before: period, accountingDay: accountingDay)
                : try AccountingCalendarEngine.nextPeriod(after: period, accountingDay: accountingDay)
            anchorDate = IncomeDates.date(from: target.startDate)
        } catch {
            errorMessage = TransactionCopy.message(for: error)
        }
    }

    /// Each read keeps its outcome, so a failure is shown as a failure instead of an empty register
    /// (#393).
    private var categoriesState: LoadState<[FinancialCategoryRecord]> {
        StoreRead.load { try FinancialCategoryManagement.all(in: modelContext) }
    }

    var categories: [FinancialCategoryRecord] { categoriesState.value ?? [] }

    private var accountsState: LoadState<[FinancialAccountRecord]> {
        StoreRead.load { try FinancialAccountManagement.active(in: modelContext) }
    }

    var accounts: [FinancialAccountRecord] { accountsState.value ?? [] }

    var rowsState: LoadState<[TransactionRecord]> {
        guard let period = currentPeriod else { return .loaded([]) }
        return StoreRead.load {
            try TransactionManagement.transactions(
                in: period,
                kind: kindFilter,
                categoryID: categoryFilter,
                accountID: accountFilter,
                searchText: searchText,
                in: modelContext
            )
        }
    }

    private var filteredRows: [TransactionRecord] { rowsState.value ?? [] }

    var actualsState: LoadState<TransactionActuals> {
        guard let period = currentPeriod else { return .loaded(TransactionActuals()) }
        return StoreRead.load { try TransactionManagement.actuals(in: period, in: modelContext) }
    }

    /// The first read on this screen that failed. The screen re-reads on every render, so there is
    /// nothing to press to try again: leaving and returning is the retry.
    var readFailure: String? {
        actualsState.failure ?? rowsState.failure ?? categoriesState.failure ?? accountsState.failure
    }

    var preferredCurrency: String {
        if let recorded = allTransactions.first?.currencyCode { return recorded }
        return primaryCurrencyCode.isEmpty ? "ZAR" : primaryCurrencyCode
    }

    var showingError: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    func perform(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            errorMessage = TransactionCopy.message(for: error)
        }
    }

    func money(_ value: Decimal, _ currencyCode: String) -> String {
        value.formatted(.currency(code: currencyCode))
    }

    func signed(_ amount: DecimalAmount, kind: TransactionKind?) -> String {
        let base = amount.decimalValue.formatted(.currency(code: amount.currencyCode))
        switch kind {
        case .income: return "+\(base)"
        case .expense, .refund: return "-\(base)"
        case .transfer, .none: return base
        }
    }

    func kindLabel(_ kind: TransactionKind) -> String {
        switch kind {
        case .income: return "income"
        case .expense: return "expense"
        case .refund: return "refund"
        case .transfer: return "transfer"
        }
    }

    /// An account's name, or both ends of a transfer: "Wallet to Bank".
    func accountText(for row: TransactionRecord, accountID: UUID) -> String {
        let own = accountLabel(accountID)
        guard row.kind == .transfer else { return own }
        guard let counterpart = try? TransactionManagement.transferCounterpart(of: row, in: modelContext),
              let counterpartAccount = counterpart.accountID else {
            return own
        }
        return row.transferDirection == .debit
            ? "\(own) to \(accountLabel(counterpartAccount))"
            : "\(accountLabel(counterpartAccount)) to \(own)"
    }

    private func accountLabel(_ accountID: UUID) -> String {
        guard let account = try? FinancialAccountManagement.account(id: accountID, in: modelContext) else {
            return "Deleted account"
        }
        return account.name
    }

    func categoryLabel(_ categoryID: UUID) -> String {
        let name = (try? FinancialCategoryManagement.label(for: categoryID, in: modelContext)) ?? nil
        return name ?? "Unknown category"
    }
}
