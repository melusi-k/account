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

// MARK: - Form

private struct TransactionForm: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let existing: TransactionRecord?
    let accountingDay: Int
    let defaultCurrencyCode: String
    let onError: (String) -> Void

    @State private var kind: TransactionKind = .expense
    @State private var amountText = ""
    @State private var currencyCode = ""
    @State private var date = Date()
    @State private var descriptionText = ""
    @State private var note = ""
    @State private var categoryID: UUID?
    @State private var accountID: UUID?
    @State private var linkedExpectedEventID: UUID?
    @State private var linkedCommitmentID: UUID?
    @State private var refundedTransactionID: UUID?
    @State private var confirmingDuplicate = false
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $kind) {
                        Text("Income").tag(TransactionKind.income)
                        Text("Expense").tag(TransactionKind.expense)
                        Text("Refund").tag(TransactionKind.refund)
                    }
                    .pickerStyle(.segmented)
                    TextField("Description", text: $descriptionText)
                    TextField("Amount", text: $amountText)
                        .keyboardType(.decimalPad)
                    Picker("Currency", selection: $currencyCode) {
                        ForEach(CurrencyPrecision.supportedCodes, id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                } footer: {
                    Text("An amount is always positive: whether it came in or went out is the type. The movement belongs to the accounting period its date falls in.")
                }

                if kind == .expense || kind == .refund {
                    Section {
                        Picker("Category", selection: $categoryID) {
                            Text("Choose a category").tag(UUID?.none)
                            ForEach(categories) { category in
                                Text(category.name).tag(UUID?.some(category.id))
                            }
                        }
                    } footer: {
                        Text("An expense and a refund both carry a category, so budget-versus-actual can say which plan the movement belongs to.")
                    }
                }

                Section {
                    Picker("Account", selection: $accountID) {
                        Text("No account").tag(UUID?.none)
                        ForEach(accountsForCurrency) { account in
                            Text(account.name).tag(UUID?.some(account.id))
                        }
                    }
                } footer: {
                    Text("Which account the money moved in or out of. Optional: a movement can be recorded before you set accounts up. An account holds one currency, so only accounts in \(currencyCode) are offered.")
                }

                if kind == .expense {
                    Section {
                        Picker("Payment toward", selection: $linkedCommitmentID) {
                            Text("Not a commitment payment").tag(UUID?.none)
                            ForEach(commitments) { commitment in
                                Text(commitment.name).tag(UUID?.some(commitment.id))
                            }
                        }
                    } footer: {
                        Text("Linking a payment to a commitment says what is paid. It never changes the capacity the commitment already uses in the plan.")
                    }
                }

                if kind == .income {
                    Section {
                        Picker("Answers expectation", selection: $linkedExpectedEventID) {
                            Text("Not against an expectation").tag(UUID?.none)
                            ForEach(expectedEvents) { event in
                                Text("\(event.expectedDateISO) expected").tag(UUID?.some(event.id))
                            }
                        }
                    } footer: {
                        Text("Linking a receipt to an expectation is how the plan learns what actually arrived.")
                    }
                }

                if kind == .refund {
                    Section {
                        Picker("Refunds", selection: $refundedTransactionID) {
                            Text("Choose the expense").tag(UUID?.none)
                            ForEach(expenses) { expense in
                                Text("\(expense.dateISO) \(expense.descriptionText)").tag(UUID?.some(expense.id))
                            }
                        }
                    } footer: {
                        Text("A refund names the expense it offsets, in the same category and currency. It reduces that expense and is never counted as income.")
                    }
                }

                Section {
                    TextField("Note", text: $note)
                }

                // #286: proof belongs to the payment, so it is offered once the movement exists and
                // has an id to hang the files on.
                if let existing {
                    PaymentEvidenceSection(paymentID: existing.id)
                }
            }
            .navigationTitle(existing == nil ? "Record a movement" : "Edit movement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(confirmDuplicate: false) }
                }
            }
            .alert("That looks like a duplicate", isPresented: $confirmingDuplicate) {
                Button("Record anyway") { save(confirmDuplicate: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("A movement with the same type, amount, currency and date is already recorded. Nothing was merged: record this one only if it really happened twice.")
            }
            .onAppear(perform: load)
        }
    }

    private var categories: [FinancialCategoryRecord] {
        ((try? FinancialCategoryManagement.selectable(in: modelContext, for: .expenseTransaction)) ?? [])
    }

    private var accountsForCurrency: [FinancialAccountRecord] {
        let all = (try? FinancialAccountManagement.active(in: modelContext)) ?? []
        return all.filter { $0.currencyCode == currencyCode }
    }

    private var commitments: [CommitmentRecord] {
        ((try? context().fetch(FetchDescriptor<CommitmentRecord>())) ?? [])
    }

    private var expectedEvents: [ExpectedIncomeEventRecord] {
        ((try? context().fetch(FetchDescriptor<ExpectedIncomeEventRecord>())) ?? [])
    }

    private var expenses: [TransactionRecord] {
        let all = (try? context().fetch(FetchDescriptor<TransactionRecord>())) ?? []
        return all.filter { $0.kindRawValue == TransactionKind.expense.rawValue }
    }

    private func context() -> ModelContext { modelContext }

    private func load() {
        guard !loaded else { return }
        loaded = true
        currencyCode = existing?.currencyCode ?? defaultCurrencyCode
        guard let existing else { return }
        kind = existing.kind ?? .expense
        amountText = existing.amountCanonical
        date = existing.date.map { IncomeDates.date(from: $0) } ?? Date()
        descriptionText = existing.descriptionText
        note = existing.note ?? ""
        categoryID = existing.categoryID
        accountID = existing.accountID
        linkedExpectedEventID = existing.linkedExpectedEventID
        linkedCommitmentID = existing.linkedCommitmentID
        refundedTransactionID = existing.kindRawValue == TransactionKind.refund.rawValue
            ? existing.linkedTransactionID
            : nil
    }

    private func save(confirmDuplicate: Bool) {
        do {
            guard let civil = IncomeDates.civil(from: date) else {
                onError("That date could not be read.")
                dismiss()
                return
            }
            var draft = TransactionDraft()
            draft.kind = kind
            draft.amount = try TransactionCopy.amount(from: amountText, currencyCode: currencyCode)
            draft.date = civil
            draft.descriptionText = descriptionText
            draft.note = note
            draft.categoryID = (kind == .expense || kind == .refund) ? categoryID : nil
            draft.accountID = accountID
            draft.linkedCommitmentID = kind == .expense ? linkedCommitmentID : nil
            draft.linkedExpectedEventID = kind == .income ? linkedExpectedEventID : nil
            draft.refundedTransactionID = kind == .refund ? refundedTransactionID : nil

            if let existing {
                try TransactionManagement.update(
                    id: existing.id,
                    with: draft,
                    confirmDuplicate: confirmDuplicate,
                    accountingDay: accountingDay,
                    in: modelContext
                )
            } else {
                try TransactionManagement.create(
                    draft,
                    confirmDuplicate: confirmDuplicate,
                    accountingDay: accountingDay,
                    in: modelContext
                )
            }
            dismiss()
        } catch TransactionError.possibleDuplicate(_) {
            confirmingDuplicate = true
        } catch {
            onError(TransactionCopy.message(for: error))
            dismiss()
        }
    }
}

// MARK: - Copy

enum TransactionCopy {
    static func amount(from text: String, currencyCode: String) throws -> DecimalAmount? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch CurrencyPrecision.validate(trimmed, currencyCode: currencyCode) {
        case .success(let amount):
            return amount
        case .failure:
            throw TransactionError.invalidAmountText
        }
    }

    static func message(for error: Error) -> String {
        if let error = error as? FinancialCategoryError {
            switch error {
            case .categoryArchived:
                return "That category is archived, so it cannot take a new movement. Restore it first."
            case .categoryNotFound:
                return "That category no longer exists."
            default:
                return "That category cannot be used for this movement."
            }
        }
        if let error = error as? TransactionAmendmentError {
            switch error {
            case .reasonRequired:
                return "A correction to a completed period needs a reason, so the audit says why."
            case .reasonTooLong(let max):
                return "That reason is too long. Keep it to \(max) characters."
            case .amendmentNeedsACompletedPeriod:
                return "That period is still open, so the movement can be edited directly instead of amended."
            case .transactionNotFound:
                return "That movement no longer exists."
            }
        }
        guard let error = error as? TransactionError else {
            return "That could not be saved. Nothing was changed."
        }
        switch error {
        case .transactionNotFound:
            return "That movement no longer exists."
        case .descriptionRequired:
            return "Say what the movement was."
        case .amountRequired:
            return "Enter the amount."
        case .amountNotPositive:
            return "Enter an amount greater than zero."
        case .invalidAmountText:
            return "Enter an amount like 1200.00, with no currency symbol."
        case .dateRequired:
            return "Choose the date the money moved."
        case .categoryRequired(kind: let kind):
            return "Choose a category for this movement."
        case .categoryNotAllowed(kind: let kind):
            return "A \(kind.rawValue) carries no category."
        case .categoryNotFound:
            return "That category no longer exists."
        case .commitmentLinkOnlyOnAnExpense:
            return "Only an expense can be a payment toward a commitment."
        case .incomeLinkOnlyOnIncome:
            return "Only income can answer an expectation."
        case .refundNeedsTheExpenseItOffsets:
            return "A refund has to name the expense it offsets."
        case .refundTargetMustBeAnExpense:
            return "A refund can only offset an expense."
        case .refundExceedsTheExpense(let remainingCanonical, let currencyCode):
            let remaining = Decimal(string: remainingCanonical) ?? 0
            let figure = remaining.formatted(.currency(code: currencyCode))
            return "The refunds on that expense may not add up to more than it cost. \(figure) of it is left to refund."
        case .expenseIsFixedByItsRefunds:
            return "An expense that has refunds cannot change its kind, amount, currency or category. Remove the refunds first."
        case .refundMustMatchTheExpense:
            return "The refund must be in the same category and currency as the expense it offsets."
        case .expenseHasRefunds:
            return "A refund is recorded against this expense, so remove the refund first."
        case .linkedExpectationNotFound:
            return "That expectation no longer exists."
        case .linkedCommitmentNotFound:
            return "That commitment no longer exists."
        case .savingsLinkOnlyOnAnExpense:
            return "Only an expense can be a contribution toward a savings goal."
        case .linkedSavingsGoalNotFound:
            return "That savings goal no longer exists."
        case .savingsGoalNeedsASavingsCategory:
            return "A contribution has to sit in a savings category. Choose a savings category for this movement."
        case .accountNotFound:
            return "That account no longer exists."
        case .accountArchived:
            return "That account is archived, so it cannot take a new movement. Restore it first."
        case .accountCurrencyMismatch:
            return "An account holds one currency, and this movement is in another. Choose an account in the same currency, or record the movement with no account."
        case .transferMustBeRecordedAsAPair:
            return "A transfer moves money between two accounts, so it is recorded as a pair. Use Record a transfer."
        case .transferSideCannotBeEdited:
            return "A transfer is one movement with two ends, so it cannot be edited on one side. Delete it and record it again."
        case .transferNeedsTwoAccounts:
            return "Choose the account the money left and the account it arrived in."
        case .transferAccountsMustDiffer:
            return "The two ends of a transfer must be different accounts."
        case .transferNeedsTheReceivedAmount:
            return "These accounts hold different currencies, so enter the amount that arrived."
        case .transferAmountsMustMatch:
            return "For one currency, the amount that left and the amount that arrived must be the same."
        case .completedPeriodRequiresAmendment:
            return "That period already has a completed account, so it can only change through an amendment."
        case .possibleDuplicate:
            return "A movement with the same type, amount, currency and date is already recorded."
        case .invalidAccountingDay:
            return "The accounting day in Settings is not valid, so the period cannot be worked out."
        }
    }
}

/// Records a transfer: one movement between two accounts, stored as a linked debit and credit.
/// Each side sits in its own account's currency, so a cross-currency transfer also records what
/// actually arrived and the implied rate as user-entered evidence. A transfer is never income or
/// expense, so it carries no category and does not touch budget-versus-actual.
private struct TransferForm: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let accountingDay: Int
    let onError: (String) -> Void

    @State private var fromAccountID: UUID?
    @State private var toAccountID: UUID?
    @State private var amountText = ""
    @State private var receivedText = ""
    @State private var date = Date()
    @State private var descriptionText = ""
    @State private var note = ""

    var body: some View {
        NavigationStack {
            Form {
                if accounts.count < 2 {
                    Section {
                        Text("A transfer moves money between two accounts, so it needs two of them. Add them in Settings, then Accounts.")
                    }
                } else {
                    Section {
                        Picker("From", selection: $fromAccountID) {
                            Text("Choose an account").tag(UUID?.none)
                            ForEach(accounts) { account in
                                Text(account.name).tag(UUID?.some(account.id))
                            }
                        }
                        Picker("To", selection: $toAccountID) {
                            Text("Choose an account").tag(UUID?.none)
                            ForEach(accounts) { account in
                                Text(account.name).tag(UUID?.some(account.id))
                            }
                        }
                        TextField("Amount sent", text: $amountText)
                            .keyboardType(.decimalPad)
                        if needsReceivedAmount {
                            TextField("Amount received", text: $receivedText)
                                .keyboardType(.decimalPad)
                        }
                        DatePicker("Date", selection: $date, displayedComponents: .date)
                        TextField("Description", text: $descriptionText)
                    } footer: {
                        Text("The amount sent is in the currency of the account it leaves\(sentCurrencyNote). A transfer is not income or expense, so it does not touch a budget.")
                    }

                    Section {
                        TextField("Note", text: $note)
                    }
                }
            }
            .navigationTitle("Transfer")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(accounts.count < 2)
                }
            }
        }
    }

    private var accounts: [FinancialAccountRecord] {
        (try? FinancialAccountManagement.active(in: modelContext)) ?? []
    }

    private var fromAccount: FinancialAccountRecord? {
        guard let fromAccountID else { return nil }
        return try? FinancialAccountManagement.account(id: fromAccountID, in: modelContext)
    }

    private var toAccount: FinancialAccountRecord? {
        guard let toAccountID else { return nil }
        return try? FinancialAccountManagement.account(id: toAccountID, in: modelContext)
    }

    private var needsReceivedAmount: Bool {
        guard let fromAccount, let toAccount else { return false }
        return fromAccount.currencyCode != toAccount.currencyCode
    }

    private var sentCurrencyNote: String {
        guard let fromAccount else { return "" }
        return ", \(fromAccount.currencyCode)"
    }

    private func save() {
        do {
            guard let civil = IncomeDates.civil(from: date) else {
                onError("That date could not be read.")
                dismiss()
                return
            }
            let fromCurrency = fromAccount?.currencyCode ?? ""
            let toCurrency = toAccount?.currencyCode ?? ""
            var draft = TransferDraft()
            draft.fromAccountID = fromAccountID
            draft.toAccountID = toAccountID
            draft.amount = try TransactionCopy.amount(from: amountText, currencyCode: fromCurrency)
            draft.receivedAmount = needsReceivedAmount
                ? try TransactionCopy.amount(from: receivedText, currencyCode: toCurrency)
                : nil
            draft.date = civil
            draft.descriptionText = descriptionText
            draft.note = note
            try TransactionManagement.recordTransfer(
                draft,
                accountingDay: accountingDay,
                in: modelContext
            )
            dismiss()
        } catch {
            onError(TransactionCopy.message(for: error))
            dismiss()
        }
    }
}

/// The correction path for a completed period. It asks for a reason before anything is written, it
/// edits the movement through exactly the rules an open-period edit uses, and it offers removal as
/// an amendment too, so a wrong movement in history can be dealt with rather than only refused.
private struct TransactionAmendmentSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let existing: TransactionRecord?
    let accountingDay: Int
    let defaultCurrencyCode: String
    let onError: (String) -> Void

    @State private var kind: TransactionKind = .expense
    @State private var amountText = ""
    @State private var currencyCode = ""
    @State private var date = Date()
    @State private var descriptionText = ""
    @State private var note = ""
    @State private var categoryID: UUID?
    @State private var accountID: UUID?
    @State private var reason = ""
    @State private var confirmingRemoval = false
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(existing == nil
                        ? "This period is completed. The movement is recorded with a reason, and the correction is audited."
                        : "This period is completed. The correction keeps what the movement was, what it becomes, and why.")
                        .font(.callout)
                }

                Section {
                    Picker("Type", selection: $kind) {
                        Text("Income").tag(TransactionKind.income)
                        Text("Expense").tag(TransactionKind.expense)
                        Text("Refund").tag(TransactionKind.refund)
                    }
                    .pickerStyle(.segmented)
                    TextField("Description", text: $descriptionText)
                    TextField("Amount", text: $amountText)
                        .keyboardType(.decimalPad)
                        .disabled(hasRefunds)
                    Picker("Currency", selection: $currencyCode) {
                        ForEach(CurrencyPrecision.supportedCodes, id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }
                    .disabled(hasRefunds)
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                    if hasRefunds {
                        Text("Refunds point at this expense, so its amount, currency and category are fixed. Remove the refunds first.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("A refund still has to match the expense it offsets, and refunds may not add up to more than that expense.")
                }

                if kind == .expense || kind == .refund {
                    Section {
                        Picker("Category", selection: $categoryID) {
                            Text("Choose a category").tag(UUID?.none)
                            ForEach(categories) { category in
                                Text(category.name).tag(UUID?.some(category.id))
                            }
                        }
                        .disabled(hasRefunds)
                    }
                }

                Section {
                    Picker("Account", selection: $accountID) {
                        Text("No account").tag(UUID?.none)
                        ForEach(accountsForCurrency) { account in
                            Text(account.name).tag(UUID?.some(account.id))
                        }
                    }
                }

                Section {
                    TextField("Why is this period being corrected?", text: $reason, axis: .vertical)
                } header: {
                    Text("Reason")
                } footer: {
                    Text("Required. The audit row carries this reason, the movement as it was, and the movement as it stands.")
                }

                if existing != nil {
                    Section {
                        Button("Remove this movement", role: .destructive) {
                            confirmingRemoval = true
                        }
                    } footer: {
                        Text("Removal is audited too: what the movement was stays in the period's amendments.")
                    }
                }
            }
            .navigationTitle(existing == nil ? "Add to a closed period" : "Correct a movement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
            .confirmationDialog(
                "Remove this movement?",
                isPresented: $confirmingRemoval,
                titleVisibility: .visible
            ) {
                Button("Remove and record why", role: .destructive) { remove() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The movement leaves the register and the audit keeps what it was and why it was removed.")
            }
            .task {
                guard !loaded else { return }
                loaded = true
                load()
            }
        }
    }

    private var categories: [FinancialCategoryRecord] {
        ((try? FinancialCategoryManagement.selectable(in: modelContext, for: .expenseTransaction)) ?? [])
    }

    private var accountsForCurrency: [FinancialAccountRecord] {
        let all = (try? FinancialAccountManagement.active(in: modelContext)) ?? []
        return all.filter { $0.currencyCode == currencyCode }
    }

    private var refundsOnTheMovement: [TransactionRecord] {
        guard let existing else { return [] }
        return (try? TransactionManagement.refundsAgainst(id: existing.id, in: modelContext)) ?? []
    }

    private var hasRefunds: Bool { !refundsOnTheMovement.isEmpty }

    private func load() {
        currencyCode = existing?.currencyCode ?? defaultCurrencyCode
        guard let existing else { return }
        kind = existing.kind ?? .expense
        amountText = existing.amountCanonical
        date = existing.date.map { IncomeDates.date(from: $0) } ?? Date()
        descriptionText = existing.descriptionText
        note = existing.note ?? ""
        categoryID = existing.categoryID
        accountID = existing.accountID
    }

    private func save() {
        do {
            guard let civil = IncomeDates.civil(from: date) else {
                onError("That date could not be read.")
                dismiss()
                return
            }
            var draft = TransactionDraft()
            draft.kind = kind
            draft.amount = try TransactionCopy.amount(from: amountText, currencyCode: currencyCode)
            draft.date = civil
            draft.descriptionText = descriptionText
            draft.note = note
            draft.categoryID = (kind == .expense || kind == .refund) ? categoryID : nil
            draft.accountID = accountID
            if let existing {
                // The links a movement already carries are kept: an amendment corrects the movement,
                // it does not quietly detach it from the commitment or expectation it answers.
                draft.linkedCommitmentID = existing.linkedCommitmentID
                draft.linkedExpectedEventID = existing.linkedExpectedEventID
                draft.refundedTransactionID = existing.kindRawValue == TransactionKind.refund.rawValue
                    ? existing.linkedTransactionID
                    : nil
                try TransactionAmendmentManagement.amend(
                    id: existing.id,
                    with: draft,
                    reason: reason,
                    accountingDay: accountingDay,
                    in: modelContext
                )
            } else {
                _ = try TransactionAmendmentManagement.record(
                    draft,
                    reason: reason,
                    accountingDay: accountingDay,
                    in: modelContext
                )
            }
            dismiss()
        } catch {
            onError(TransactionCopy.message(for: error))
            dismiss()
        }
    }

    private func remove() {
        guard let existing else { return }
        do {
            try TransactionAmendmentManagement.remove(id: existing.id, reason: reason, in: modelContext)
            dismiss()
        } catch {
            onError(TransactionCopy.message(for: error))
            dismiss()
        }
    }
}
