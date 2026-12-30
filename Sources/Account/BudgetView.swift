import SwiftData
import SwiftUI

/// FIN-05 (issue #80): the period's plan, reached from Settings. One budget per accounting period,
/// a planned amount per category, and the five figures the plan is read by: expected income,
/// committed obligations, balances carried in from the period before (FIN-12), allocations and what
/// is unallocated. An allocation is an intention, so nothing here creates a transaction or moves
/// money, and a plan that is short of income is stated as a fact rather than dressed up as an error.
struct BudgetView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("accountingDay") private var accountingDay = 1
    @AppStorage("primaryCurrencyCode") private var primaryCurrencyCode = ""

    @Query(sort: [SortDescriptor(\BudgetRecord.periodStartISO)])
    private var budgets: [BudgetRecord]
    @Query(sort: [SortDescriptor(\BudgetAllocationRecord.amountCanonical)])
    private var allocations: [BudgetAllocationRecord]

    @State private var showingAllocationForm = false
    @State private var editingAllocation: BudgetAllocationRecord?
    @State private var errorMessage: String?

    var body: some View {
        List {
            if let period = currentPeriod {
                periodSection(period)
                rolloverSection
                comparisonSection
                if let budget = currentBudget {
                    summarySection(budget)
                    obligationsSection(budget)
                    allocationsSection(budget)
                } else {
                    startSection(period)
                }
            } else {
                Section {
                    Text("The accounting day in Settings could not be read, so the period cannot be worked out.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Budget")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let budget = currentBudget, !budget.isCompleted {
                    Button {
                        editingAllocation = nil
                        showingAllocationForm = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .sheet(isPresented: $showingAllocationForm) {
            if let budget = currentBudget {
                BudgetAllocationForm(
                    budget: budget,
                    existing: editingAllocation,
                    defaultCurrencyCode: preferredCurrency(budget)
                ) { message in
                    errorMessage = message
                }
            }
        }
        .alert("Budget", isPresented: showingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: Sections

    private func periodSection(_ period: AccountingPeriod) -> some View {
        Section {
            LabeledContent("Period", value: "\(period.startDate.iso8601) to \(period.endDate.iso8601)")
            if let budget = currentBudget {
                LabeledContent("Plan", value: budget.isCompleted ? "Completed" : "Open")
            }
        } header: {
            Text("Accounting period")
        } footer: {
            Text("A budget belongs to one accounting period, the same period the monthly account uses. Changing the accounting day takes effect from the next period, and a completed period never moves.")
        }
    }

    /// FIN-12 (issue #87): the rollover screen is reached from the budget it is about, not from a
    /// separate tab. The balances it carries are this period's opening balances, read by the plan
    /// above, so the two screens show one set of figures rather than two.
    private var rolloverSection: some View {
        Section {
            NavigationLink("Rollover") {
                RolloverView()
            }
        } footer: {
            Text("Choose which categories carry a closing balance into the next period, and confirm the balances that carried into this one.")
        }
    }

    /// FIN-09 (issue #84): the comparison screen is reached from the plan it compares, the way the
    /// rollover screen is. It reads the same period and the same figures, so the two screens show
    /// one set of numbers rather than two.
    private var comparisonSection: some View {
        Section {
            NavigationLink("Budget versus actual") {
                BudgetVersusActualView()
            }
        } footer: {
            Text("What this period planned against what the register recorded, by category, with the figures it cannot produce stated rather than shown as zero.")
        }
    }

    @ViewBuilder
    private func summarySection(_ budget: BudgetRecord) -> some View {
        let summary = try? BudgetManagement.summary(budgetID: budget.id, in: modelContext)
        Section {
            if let summary {
                if summary.expectedIncome.isEmpty {
                    LabeledContent("Expected income", value: "None recorded")
                } else {
                    ForEach(summary.expectedIncome.sorted(by: { $0.key < $1.key }), id: \.key) { code, value in
                        LabeledContent("Expected income (\(code))", value: money(value, code))
                    }
                }
                if !summary.carriedIn.isEmpty {
                    ForEach(summary.carriedIn.sorted(by: { $0.key < $1.key }), id: \.key) { code, value in
                        LabeledContent("Carried in (\(code))", value: money(value, code))
                    }
                }
                if let committed = summary.committedObligations {
                    if committed.isEmpty {
                        LabeledContent("Committed obligations", value: "None due")
                    } else {
                        ForEach(committed.sorted(by: { $0.key < $1.key }), id: \.key) { code, value in
                            LabeledContent("Committed obligations (\(code))", value: money(value, code))
                        }
                    }
                } else if let reason = summary.committedObligationsUnavailableReason {
                    LabeledContent("Committed obligations", value: "Not counted yet")
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if summary.allocated.isEmpty {
                    LabeledContent("Allocated", value: "Nothing planned yet")
                } else {
                    ForEach(summary.allocated.sorted(by: { $0.key < $1.key }), id: \.key) { code, value in
                        LabeledContent("Allocated (\(code))", value: money(value, code))
                    }
                }
                if let unallocated = summary.unallocated {
                    ForEach(unallocated.sorted(by: { $0.key < $1.key }), id: \.key) { code, value in
                        LabeledContent("Unallocated income (\(code))", value: money(value, code))
                    }
                    if summary.isShortfall {
                        Text("That is more planned than is expected for this period.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    LabeledContent("Unallocated income", value: "Unavailable")
                    if let reason = summary.unallocatedUnavailableReason {
                        Text(reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let available = summary.available {
                    ForEach(available.sorted(by: { $0.key < $1.key }), id: \.key) { code, value in
                        LabeledContent("Available to allocate (\(code))", value: money(value, code))
                    }
                    if summary.isOverspent {
                        Text("More is planned for this period than it has: income left plus the balances carried in do not cover it.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    LabeledContent("Available to allocate", value: "Unavailable")
                    if let reason = summary.availableUnavailableReason {
                        Text(reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("This period")
        } footer: {
            Text("Unallocated income is expected income minus committed obligations minus what you planned. Available to allocate is that figure plus the balances carried in from the period before. Planning less than you expect is a fact, not a warning, and planning more is stated plainly rather than treated as an error.")
        }
    }

    /// The obligations the plan carries automatically. Nothing here is editable: they come from the
    /// commitments the user already has, counted once for the occurrences that fall in the period.
    @ViewBuilder
    private func obligationsSection(_ budget: BudgetRecord) -> some View {
        let obligations = obligationsForCurrentPeriod()
        if !obligations.isEmpty {
            Section {
                ForEach(obligations) { obligation in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(obligation.name)
                            Spacer()
                            if let total = obligation.totalScheduledAmount,
                               let currencyCode = obligation.scheduledAmount?.currencyCode {
                                Text(money(total, currencyCode))
                            } else {
                                Text("No amount")
                            }
                        }
                        Text(obligationDetail(obligation))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Committed obligations")
            } footer: {
                Text("These come from commitments you already have, counted once for the occurrences that fall in this period. You never re-enter them as budget lines, and an obligation that is not paid yet still uses planned capacity without counting as spending.")
            }
        }
    }

    private func allocationsSection(_ budget: BudgetRecord) -> some View {
        Section {
            let rows = allocationsFor(budget)
            if rows.isEmpty {
                Text("No category is planned yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(rows) { allocation in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(categoryLabel(allocation.categoryID))
                        Spacer()
                        if let amount = allocation.amount {
                            Text(money(amount.decimalValue, amount.currencyCode))
                        }
                    }
                    if let note = allocation.note, !note.isEmpty {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .swipeActions(edge: .trailing) {
                    if !budget.isCompleted {
                        Button(role: .destructive) {
                            perform { try BudgetManagement.removeAllocation(id: allocation.id, in: modelContext) }
                        } label: {
                            Label("Remove", systemImage: "trash")
                        }
                        Button {
                            editingAllocation = allocation
                            showingAllocationForm = true
                        } label: {
                            Label("Edit", systemImage: "pencil")
                        }
                        .tint(.blue)
                    }
                }
            }
        } header: {
            Text("Planned by category")
        } footer: {
            Text("A category with no planned amount is unplanned, which is not the same as planning zero. Planned amounts are intentions only: they never appear as spending or income.")
        }
    }

    private func startSection(_ period: AccountingPeriod) -> some View {
        Section {
            Button("Start this period's plan") {
                perform {
                    _ = try BudgetManagement.openBudget(period: period, in: modelContext)
                }
            }
        } footer: {
            Text("One budget per accounting period. Opening it plans nothing by itself: you add the categories you want to plan for.")
        }
    }

    // MARK: Derived values

    private var currentPeriod: AccountingPeriod? {
        guard let today = IncomeDates.civil(from: .now) else { return nil }
        return try? BudgetRules.period(containing: today, accountingDay: accountingDay)
    }

    private var currentBudget: BudgetRecord? {
        guard let period = currentPeriod else { return nil }
        let start = period.startDate.iso8601
        return budgets.first { $0.periodStartISO == start }
    }

    private func allocationsFor(_ budget: BudgetRecord) -> [BudgetAllocationRecord] {
        allocations.filter { $0.budgetID == budget.id }
    }

    private func obligationsForCurrentPeriod() -> [CommitmentObligation] {
        guard let period = currentPeriod, let today = IncomeDates.civil(from: .now) else { return [] }
        return (try? CommitmentCapacity.obligations(period: period, today: today, in: modelContext)) ?? []
    }

    private func obligationDetail(_ obligation: CommitmentObligation) -> String {
        let occurrences = obligation.occurrenceCount == 1
            ? "1 occurrence"
            : "\(obligation.occurrenceCount) occurrences"
        let state: String
        switch obligation.state {
        case .notYetDue: state = "not due yet"
        case .due: state = "due, unpaid"
        case .partiallyPaid: state = "partly paid"
        case .paid: state = "paid"
        }
        return "\(occurrences), \(state)"
    }

    private func categoryLabel(_ categoryID: UUID) -> String {
        (try? FinancialCategoryManagement.label(for: categoryID, in: modelContext)) ?? "Unknown category"
    }

    private func preferredCurrency(_ budget: BudgetRecord) -> String {
        if let planned = allocationsFor(budget).first?.currencyCode { return planned }
        if let summary = try? BudgetManagement.summary(budgetID: budget.id, in: modelContext),
           let only = summary.expectedIncome.keys.sorted().first {
            return only
        }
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
            errorMessage = BudgetCopy.message(for: error)
        }
    }

    private func money(_ value: Decimal, _ currencyCode: String) -> String {
        value.formatted(.currency(code: currencyCode))
    }
}

// MARK: - Allocation form

private struct BudgetAllocationForm: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: [SortDescriptor(\FinancialCategoryRecord.sortOrder)])
    private var categories: [FinancialCategoryRecord]

    let budget: BudgetRecord
    let existing: BudgetAllocationRecord?
    let defaultCurrencyCode: String
    let onError: (String) -> Void

    @State private var categoryID: UUID?
    @State private var amountText = ""
    @State private var currencyCode = ""
    @State private var note = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Category", selection: $categoryID) {
                        Text("Choose a category").tag(UUID?.none)
                        ForEach(selectable) { category in
                            Text(category.name).tag(UUID?.some(category.id))
                        }
                    }
                    TextField("Planned amount", text: $amountText)
                        .keyboardType(.decimalPad)
                    Picker("Currency", selection: $currencyCode) {
                        ForEach(currencyChoices, id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }
                    TextField("Note", text: $note)
                } footer: {
                    Text("This is what you intend to spend or save in this category this period. It moves no money and creates no transaction.")
                }
            }
            .navigationTitle(existing == nil ? "Plan a category" : "Edit planned amount")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
            .onAppear(perform: load)
        }
    }

    private var selectable: [FinancialCategoryRecord] {
        ((try? FinancialCategoryManagement.selectable(in: modelContext, for: .budgetAllocation)) ?? [])
    }

    /// The currencies this plan may use: the period's expected income when it is known, otherwise
    /// the one already planned, otherwise the app's primary currency.
    private var currencyChoices: [String] {
        let expected = (try? BudgetManagement.summary(budgetID: budget.id, in: modelContext))?
            .expectedIncome.keys.sorted() ?? []
        if !expected.isEmpty { return expected }
        return [defaultCurrencyCode]
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        currencyCode = existing?.currencyCode ?? defaultCurrencyCode
        guard let existing else { return }
        categoryID = existing.categoryID
        amountText = existing.amountCanonical
        note = existing.note ?? ""
    }

    private func save() {
        guard let categoryID else {
            onError("Choose a category to plan for.")
            dismiss()
            return
        }
        do {
            guard let amount = try BudgetCopy.amount(from: amountText, currencyCode: currencyCode) else {
                onError("Enter the amount you plan to spend or save.")
                dismiss()
                return
            }
            try BudgetManagement.setAllocation(
                budgetID: budget.id,
                categoryID: categoryID,
                amount: amount,
                note: note,
                in: modelContext
            )
            dismiss()
        } catch {
            onError(BudgetCopy.message(for: error))
            dismiss()
        }
    }
}

// MARK: - Copy

enum BudgetCopy {
    static func amount(from text: String, currencyCode: String) throws -> DecimalAmount? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch CurrencyPrecision.validate(trimmed, currencyCode: currencyCode) {
        case .success(let amount):
            return amount
        case .failure(.ambiguousSeparator):
            throw BudgetError.ambiguousAmountSeparator
        case .failure:
            throw BudgetError.invalidAmountText
        }
    }

    static func message(for error: Error) -> String {
        if let error = error as? FinancialCategoryError {
            switch error {
            case .categoryArchived:
                return "That category is archived, so it cannot be planned for. Restore it first."
            case .categoryNotFound:
                return "That category no longer exists."
            default:
                return "That category cannot be used for a budget line."
            }
        }
        guard let error = error as? BudgetError else {
            return "That could not be saved. Nothing was changed."
        }
        switch error {
        case .budgetNotFound:
            return "That budget no longer exists."
        case .allocationNotFound:
            return "That planned amount no longer exists."
        case .categoryNotFound:
            return "That category no longer exists."
        case .completedBudgetIsImmutable:
            return "This budget is completed, so its plan cannot change."
        case .completedPeriodRequiresAmendment:
            return "That period already has a completed account, so its plan can only change through an amendment."
        case .amountNotPositive:
            return "Enter an amount greater than zero. A category with no plan is simply unplanned."
        case .ambiguousAmountSeparator:
            return CurrencyPrecision.ambiguousSeparatorGuidance
        case .invalidAmountText:
            return "Enter an amount like 1200.00, with no currency symbol."
        case .currencyNotInPlan(let expected, let given):
            return "This period plans in \(expected.joined(separator: ", ")), so a \(given) amount would change the currency of the plan. Nothing was changed."
        case .invalidAccountingDay:
            return "The accounting day in Settings is not valid, so the period cannot be worked out."
        }
    }
}
