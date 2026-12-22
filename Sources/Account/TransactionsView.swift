import SwiftData
import SwiftUI

/// FIN-07 (issue #82): the register. Every movement here was typed in by the user, with no bank
/// connection anywhere in the path, and each one belongs to the accounting period its own date falls
/// in. Income and expense are kept apart, a refund reduces the expense it names, and a transfer is
/// counted but never enters either total.
struct TransactionsView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("accountingDay") private var accountingDay = 1
    @AppStorage("primaryCurrencyCode") private var primaryCurrencyCode = ""

    @Query(sort: [SortDescriptor(\TransactionRecord.dateISO, order: .reverse)])
    private var allTransactions: [TransactionRecord]

    @Query(sort: [SortDescriptor(\TransactionAmendmentRecord.occurredAt, order: .reverse)])
    private var allAmendments: [TransactionAmendmentRecord]

    @State private var kindFilter: TransactionKind?
    @State private var categoryFilter: UUID?
    @State private var accountFilter: UUID?
    @State private var searchText = ""
    @State private var showingForm = false
    @State private var showingTransfer = false
    @State private var showingCSVPreview = false
    @State private var editing: TransactionRecord?
    @State private var errorMessage: String?
    /// Which period the register is showing. The register reads history, so it is anchored to a date
    /// the user can step, not to today.
    @State private var anchorDate = Date()
    @State private var correcting: TransactionRecord?
    @State private var addingToAClosedPeriod = false

    var body: some View {
        List {
            navigationSection
            if let failure = readFailure {
                CouldNotLoadSection(subject: "These movements", reason: failure)
            }
            totalsSection
            filterSection
            movementsSection
            amendmentsSection
        }
        .navigationTitle("Transactions")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Search descriptions and notes")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showingCSVPreview = true } label: {
                        Label("Import from a CSV", systemImage: "doc.text")
                    }
                    if periodIsCompleted {
                        Button {
                            addingToAClosedPeriod = true
                        } label: {
                            Label("Record a movement in this period", systemImage: "plus")
                        }
                    } else {
                        Button {
                            editing = nil
                            showingForm = true
                        } label: {
                            Label("Record a movement", systemImage: "plus")
                        }
                        Button {
                            showingTransfer = true
                        } label: {
                            Label("Record a transfer", systemImage: "arrow.left.arrow.right")
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add")
            }
        }
        .sheet(isPresented: $showingCSVPreview) {
            NavigationStack { CSVPreviewFlow() }
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: $showingForm) {
            TransactionForm(
                existing: editing,
                accountingDay: accountingDay,
                defaultCurrencyCode: preferredCurrency
            ) { message in
                errorMessage = message
            }
        }
        .sheet(isPresented: $showingTransfer) {
            TransferForm(accountingDay: accountingDay) { message in
                errorMessage = message
            }
        }
        .sheet(item: $correcting) { record in
            TransactionAmendmentSheet(
                existing: record,
                accountingDay: accountingDay,
                defaultCurrencyCode: preferredCurrency
            ) { message in
                errorMessage = message
            }
        }
        .sheet(isPresented: $addingToAClosedPeriod) {
            TransactionAmendmentSheet(
                existing: nil,
                accountingDay: accountingDay,
                defaultCurrencyCode: preferredCurrency
            ) { message in
                errorMessage = message
            }
        }
        .alert("Transactions", isPresented: showingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: Sections

    private var navigationSection: some View {
        Section {
            HStack {
                Button {
                    step(backwards: true)
                } label: {
                    Label("Previous period", systemImage: "chevron.left")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Previous period")
                Spacer()
                Button("Today") { anchorDate = Date() }
                    .buttonStyle(.borderless)
                    .disabled(isShowingTheCurrentPeriod)
                Spacer()
                Button {
                    step(backwards: false)
                } label: {
                    Label("Next period", systemImage: "chevron.right")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .disabled(isShowingTheCurrentPeriod)
                .accessibilityLabel("Next period")
            }
            if periodIsCompleted {
                Text("This period is completed, so its movements are history. Correct one with a reason, and the correction is audited.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var totalsSection: some View {
        if let period = currentPeriod, let actuals = actualsState.value {
            Section {
                LabeledContent("Period", value: "\(period.startDate.iso8601) to \(period.endDate.iso8601)")
                if actuals.income.isEmpty {
                    LabeledContent("Income recorded", value: "None")
                } else {
                    ForEach(actuals.income.keys.sorted(), id: \.self) { code in
                        LabeledContent("Income recorded (\(code))", value: money(actuals.income[code] ?? 0, code))
                    }
                }
                if actuals.expenses.isEmpty {
                    LabeledContent("Expenses recorded", value: "None")
                } else {
                    ForEach(actuals.expenses.keys.sorted(), id: \.self) { code in
                        LabeledContent("Expenses recorded (\(code))", value: money(actuals.expenses[code] ?? 0, code))
                    }
                }
                if actuals.transferCount > 0 {
                    LabeledContent("Transfers", value: "\(actuals.transferCount), excluded from both totals")
                }
            } header: {
                Text("This period")
            } footer: {
                Text("These are movements you recorded, not what you expected. A refund reduces the expense it belongs to and is never income, and a transfer counts as neither.")
            }
        }
    }

    private var filterSection: some View {
        Section {
            Picker("Type", selection: $kindFilter) {
                Text("All").tag(TransactionKind?.none)
                Text("Income").tag(TransactionKind?.some(.income))
                Text("Expense").tag(TransactionKind?.some(.expense))
                Text("Refund").tag(TransactionKind?.some(.refund))
                Text("Transfer").tag(TransactionKind?.some(.transfer))
            }
            Picker("Category", selection: $categoryFilter) {
                Text("All categories").tag(UUID?.none)
                ForEach(categories) { category in
                    Text(category.name).tag(UUID?.some(category.id))
                }
            }
            if !accounts.isEmpty {
                Picker("Account", selection: $accountFilter) {
                    Text("All accounts").tag(UUID?.none)
                    ForEach(accounts) { account in
                        Text(account.name).tag(UUID?.some(account.id))
                    }
                }
            }
        } header: {
            Text("Filter")
        }
    }

    @ViewBuilder
    private var movementsSection: some View {
        Section {
            if let rows = rowsState.value {
                if rows.isEmpty {
                    Text("Nothing recorded for this filter.")
                        .foregroundStyle(.secondary)
                }
                ForEach(rows) { row in
                    rowView(row)
                }
            }
        } header: {
            Text("Movements")
        }
    }

    @ViewBuilder
    private var amendmentsSection: some View {
        let rows = periodAmendments
        if !rows.isEmpty {
            Section {
                ForEach(rows) { amendment in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(amendmentLabel(amendment))
                        Text(amendment.reason)
                            .font(.caption)
                        Text(amendment.occurredAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Amendments to this period")
            } footer: {
                Text("A correction keeps what the movement was, what it became, and why. The period's totals are calculated from the movements as they stand now.")
            }
        }
    }

    private func amendmentLabel(_ amendment: TransactionAmendmentRecord) -> String {
        switch amendment.kind {
        case .created:
            return "Movement added to a completed period"
        case .edited:
            return amendment.changedFields.isEmpty
                ? "Movement corrected"
                : "Corrected: " + amendment.changedFields.joined(separator: ", ")
        case .deleted:
            return "Movement removed from a completed period"
        case .none:
            return "Amendment"
        }
    }

    private func rowView(_ row: TransactionRecord) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(row.descriptionText.isEmpty ? "Untitled movement" : row.descriptionText)
                Spacer()
                if let amount = row.amount {
                    Text(signed(amount, kind: row.kind))
                }
            }
            HStack(spacing: 6) {
                Text(row.dateISO)
                if let kind = row.kind {
                    Text(kindLabel(kind))
                }
                if let categoryID = row.categoryID {
                    Text(categoryLabel(categoryID))
                }
                if let accountID = row.accountID {
                    Text(accountText(for: row, accountID: accountID))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if let note = row.note, !note.isEmpty {
                Text(note)
                    .font(.caption)
            }
        }
        .swipeActions(edge: .trailing) {
            if periodIsCompleted {
                Button {
                    correcting = row
                } label: {
                    Label("Correct", systemImage: "pencil.line")
                }
                .tint(.orange)
            } else {
                Button(role: .destructive) {
                    perform { try TransactionManagement.delete(id: row.id, in: modelContext) }
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                Button {
                    editing = row
                    showingForm = true
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                .tint(.blue)
            }
        }
    }

    // MARK: Derived values

    private var currentPeriod: AccountingPeriod? {
        guard let anchored = IncomeDates.civil(from: anchorDate) else { return nil }
        return try? TransactionRules.period(containing: anchored, accountingDay: accountingDay)
    }

    private var periodIsCompleted: Bool {
        guard let period = currentPeriod else { return false }
        return (try? IncomeManagement.isCompleted(period, in: modelContext)) ?? false
    }

    private var isShowingTheCurrentPeriod: Bool {
        guard let today = IncomeDates.civil(from: .now),
              let todayPeriod = try? TransactionRules.period(containing: today, accountingDay: accountingDay) else {
            return true
        }
        return todayPeriod == currentPeriod
    }

    private var periodAmendments: [TransactionAmendmentRecord] {
        guard let period = currentPeriod else { return [] }
        return allAmendments.filter {
            $0.periodStartISO == period.startDate.iso8601 && $0.periodEndISO == period.endDate.iso8601
        }
    }

    private func step(backwards: Bool) {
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

    private var categories: [FinancialCategoryRecord] { categoriesState.value ?? [] }

    private var accountsState: LoadState<[FinancialAccountRecord]> {
        StoreRead.load { try FinancialAccountManagement.active(in: modelContext) }
    }

    private var accounts: [FinancialAccountRecord] { accountsState.value ?? [] }

    private var rowsState: LoadState<[TransactionRecord]> {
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

    private var actualsState: LoadState<TransactionActuals> {
        guard let period = currentPeriod else { return .loaded(TransactionActuals()) }
        return StoreRead.load { try TransactionManagement.actuals(in: period, in: modelContext) }
    }

    /// The first read on this screen that failed. The screen re-reads on every render, so there is
    /// nothing to press to try again: leaving and returning is the retry.
    private var readFailure: String? {
        actualsState.failure ?? rowsState.failure ?? categoriesState.failure ?? accountsState.failure
    }

    private var preferredCurrency: String {
        if let recorded = allTransactions.first?.currencyCode { return recorded }
        return primaryCurrencyCode.isEmpty ? "ZAR" : primaryCurrencyCode
    }

    private var showingError: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    private func perform(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            errorMessage = TransactionCopy.message(for: error)
        }
    }

    private func money(_ value: Decimal, _ currencyCode: String) -> String {
        value.formatted(.currency(code: currencyCode))
    }

    private func signed(_ amount: DecimalAmount, kind: TransactionKind?) -> String {
        let base = amount.decimalValue.formatted(.currency(code: amount.currencyCode))
        switch kind {
        case .income: return "+\(base)"
        case .expense, .refund: return "-\(base)"
        case .transfer, .none: return base
        }
    }

    private func kindLabel(_ kind: TransactionKind) -> String {
        switch kind {
        case .income: return "income"
        case .expense: return "expense"
        case .refund: return "refund"
        case .transfer: return "transfer"
        }
    }

    /// An account's name, or both ends of a transfer: "Wallet to Bank".
    private func accountText(for row: TransactionRecord, accountID: UUID) -> String {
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

    private func categoryLabel(_ categoryID: UUID) -> String {
        let name = (try? FinancialCategoryManagement.label(for: categoryID, in: modelContext)) ?? nil
        return name ?? "Unknown category"
    }
}
