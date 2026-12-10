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

    @State private var kindFilter: TransactionKind?
    @State private var categoryFilter: UUID?
    @State private var searchText = ""
    @State private var showingForm = false
    @State private var editing: TransactionRecord?
    @State private var errorMessage: String?

    var body: some View {
        List {
            totalsSection
            filterSection
            movementsSection
        }
        .navigationTitle("Transactions")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Search descriptions and notes")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editing = nil
                    showingForm = true
                } label: {
                    Image(systemName: "plus")
                }
            }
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
        .alert("Transactions", isPresented: showingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var totalsSection: some View {
        if let period = currentPeriod {
            let actuals = (try? TransactionManagement.actuals(in: period, in: modelContext)) ?? TransactionActuals()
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
        } header: {
            Text("Filter")
        }
    }

    @ViewBuilder
    private var movementsSection: some View {
        Section {
            let rows = filteredRows
            if rows.isEmpty {
                Text("Nothing recorded for this filter.")
                    .foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                rowView(row)
            }
        } header: {
            Text("Movements")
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
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if let note = row.note, !note.isEmpty {
                Text(note)
                    .font(.caption)
            }
        }
        .swipeActions(edge: .trailing) {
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

    // MARK: Derived values

    private var currentPeriod: AccountingPeriod? {
        guard let today = IncomeDates.civil(from: .now) else { return nil }
        return try? TransactionRules.period(containing: today, accountingDay: accountingDay)
    }

    private var categories: [FinancialCategoryRecord] {
        (try? FinancialCategoryManagement.all(in: modelContext)) ?? []
    }

    private var filteredRows: [TransactionRecord] {
        guard let period = currentPeriod else { return [] }
        return (try? TransactionManagement.transactions(
            in: period,
            kind: kindFilter,
            categoryID: categoryFilter,
            searchText: searchText,
            in: modelContext
        )) ?? []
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

    private func categoryLabel(_ categoryID: UUID) -> String {
        guard let name = try? FinancialCategoryManagement.label(for: categoryID, in: modelContext),
              let name else { return "Unknown category" }
        return name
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
        case .refundMustMatchTheExpense:
            return "The refund must be in the same category and currency as the expense it offsets."
        case .expenseHasRefunds:
            return "A refund is recorded against this expense, so remove the refund first."
        case .linkedExpectationNotFound:
            return "That expectation no longer exists."
        case .linkedCommitmentNotFound:
            return "That commitment no longer exists."
        case .transfersNeedFinancialAccounts:
            return "A transfer is two sides of one movement, and it needs financial accounts. Accounts arrive with a later capability, so nothing was recorded."
        case .completedPeriodRequiresAmendment:
            return "That period already has a completed account, so it can only change through an amendment."
        case .possibleDuplicate:
            return "A movement with the same type, amount, currency and date is already recorded."
        case .invalidAccountingDay:
            return "The accounting day in Settings is not valid, so the period cannot be worked out."
        }
    }
}
