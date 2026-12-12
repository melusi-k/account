import SwiftData
import SwiftUI

// FIN-11 (issue #86): the savings screen. A goal is created, edited, put away and contributed to
// from here. Every figure on it is read from the register through SavingsGoalManagement, so the
// screen cannot show a progress the records do not hold.

struct SavingsGoalsView: View {
    @Environment(\.modelContext) private var modelContext

    @State private var goals: [SavingsGoalRecord] = []
    @State private var archivedGoals: [SavingsGoalRecord] = []
    @State private var progress: [UUID: [String: Decimal]] = [:]
    @State private var errorMessage: String?
    @State private var editing: SavingsGoalRecord?
    @State private var isCreating = false
    @State private var contributingTo: SavingsGoalRecord?

    var body: some View {
        List {
            if goals.isEmpty {
                ContentUnavailableView(
                    "No savings goals yet",
                    systemImage: "banknote",
                    description: Text("A goal is what you are saving toward. Add one, then record what you put toward it.")
                )
            } else {
                Section {
                    ForEach(goals) { goal in
                        goalRow(goal)
                    }
                } footer: {
                    Text("Progress is the total of the contributions recorded against each goal, not a figure typed in here.")
                }
            }
            if !archivedGoals.isEmpty {
                Section {
                    ForEach(archivedGoals) { goal in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(goal.name)
                                Text("Put away. Its contributions are still recorded.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Restore") { restore(goal) }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("savings-restore-\(goal.name)")
                        }
                    }
                } header: {
                    Text("Put away")
                } footer: {
                    Text("A goal you put away keeps every contribution it had. Restoring it brings it back to the list above.")
                }
            }
            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Savings goals")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isCreating = true
                } label: {
                    Label("Add goal", systemImage: "plus")
                }
                .accessibilityIdentifier("savings-add-goal")
            }
        }
        .sheet(isPresented: $isCreating) {
            SavingsGoalFormView(goal: nil) { reload() }
        }
        .sheet(item: $editing) { goal in
            SavingsGoalFormView(goal: goal) { reload() }
        }
        .sheet(item: $contributingTo) { goal in
            SavingsContributionFormView(goal: goal) { reload() }
        }
        .onAppear(perform: reload)
    }

    @ViewBuilder
    private func goalRow(_ goal: SavingsGoalRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(goal.name).font(.headline)
                Spacer()
                if let target = goal.targetAmount {
                    Text("Target \(formatted(target.decimalValue, target.currencyCode))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            let totals = progress[goal.id] ?? [:]
            if totals.isEmpty {
                Text("Nothing contributed yet").font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(totals.keys.sorted(), id: \.self) { code in
                    let contributed = totals[code] ?? 0
                    Text("\(formatted(contributed, code)) contributed")
                        .font(.subheadline)
                        .accessibilityIdentifier("savings-progress-\(goal.name)-\(code)")
                    if let target = goal.targetAmount, target.currencyCode == code {
                        Text("\(formatted(max(0, target.decimalValue - contributed), code)) to go")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            HStack(spacing: 12) {
                Button("Contribute") { contributingTo = goal }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("savings-contribute-\(goal.name)")
                Button("Edit") { editing = goal }
                    .buttonStyle(.bordered)
                Button("Put away") { archive(goal) }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("savings-putaway-\(goal.name)")
            }
            .font(.caption)
        }
        .padding(.vertical, 4)
    }

    private func formatted(_ value: Decimal, _ code: String) -> String {
        value.formatted(.currency(code: code))
    }

    private func restore(_ goal: SavingsGoalRecord) {
        do {
            try SavingsGoalManagement.unarchiveGoal(id: goal.id, in: modelContext)
            reload()
        } catch {
            errorMessage = "That goal could not be restored. Nothing was changed."
        }
    }

    private func archive(_ goal: SavingsGoalRecord) {
        do {
            try SavingsGoalManagement.archiveGoal(id: goal.id, in: modelContext)
            reload()
        } catch {
            errorMessage = "That goal could not be put away. Nothing was changed."
        }
    }

    private func reload() {
        do {
            goals = try SavingsGoalManagement.goals(in: modelContext)
            archivedGoals = try SavingsGoalManagement.goals(in: modelContext, includeArchived: true)
                .filter(\.isArchived)
            var totals: [UUID: [String: Decimal]] = [:]
            for goal in goals {
                totals[goal.id] = try SavingsGoalManagement.progress(forGoalID: goal.id, in: modelContext)
            }
            progress = totals
            errorMessage = nil
        } catch {
            errorMessage = "The goals could not be loaded."
        }
    }
}

/// Create or edit a goal. Every figure but the name is optional: a goal with no target and no date
/// is a real goal, shown without a percentage rather than with an invented one.
struct SavingsGoalFormView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let goal: SavingsGoalRecord?
    let onSaved: () -> Void

    @State private var name = ""
    @State private var targetAmountText = ""
    @State private var currencyCode = "ZAR"
    @State private var hasTargetDate = false
    @State private var targetDate = Date()
    @State private var errorMessage: String?
    @State private var didLoad = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .accessibilityIdentifier("savings-goal-name")
                } footer: {
                    Text("What you are saving toward, in your own words.")
                }
                Section {
                    TextField("Target amount", text: $targetAmountText)
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("savings-goal-target")
                    TextField("Currency", text: $currencyCode)
                        .textInputAutocapitalization(.characters)
                        .accessibilityIdentifier("savings-goal-currency")
                } header: {
                    Text("Target")
                } footer: {
                    Text("Leave both empty for a goal with no target. A goal without a target is shown with what you have contributed and nothing more.")
                }
                Section {
                    Toggle("Target date", isOn: $hasTargetDate)
                        .accessibilityIdentifier("savings-goal-has-date")
                    if hasTargetDate {
                        DatePicker("Date", selection: $targetDate, displayedComponents: .date)
                    }
                } footer: {
                    Text("Optional. The date is a reminder to you, never a deadline the app judges you against.")
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle(goal == nil ? "New goal" : "Edit goal")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .accessibilityIdentifier("savings-goal-save")
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !didLoad, let goal else { didLoad = true; return }
        didLoad = true
        name = goal.name
        targetAmountText = goal.targetAmountCanonical ?? ""
        currencyCode = goal.currencyCode ?? "ZAR"
        if let iso = goal.targetDateISO, let date = try? CivilDate(iso8601: iso) {
            hasTargetDate = true
            targetDate = date.dateForPicker()
        }
    }

    private func save() {
        var draft = SavingsGoalDraft()
        draft.name = name
        draft.targetAmountText = targetAmountText
        draft.currencyCode = currencyCode
        if hasTargetDate {
            draft.targetDate = CivilDate(localDate: targetDate)
        }
        do {
            if let goal {
                try SavingsGoalManagement.updateGoal(id: goal.id, with: draft, in: modelContext)
            } else {
                try SavingsGoalManagement.createGoal(draft, in: modelContext)
            }
            onSaved()
            dismiss()
        } catch SavingsGoalError.nameRequired {
            errorMessage = "Give the goal a name."
        } catch SavingsGoalError.targetNeedsACurrency {
            errorMessage = "A target needs a currency, so the amount means something."
        } catch {
            errorMessage = "That goal could not be saved. Nothing was changed."
        }
    }
}

/// Record a contribution: an ordinary expense in a savings category, with the goal named on it.
struct SavingsContributionFormView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage("accountingDay") private var accountingDay = 1

    let goal: SavingsGoalRecord
    let onSaved: () -> Void

    @AppStorage("primaryCurrencyCode") private var primaryCurrencyCode = ""
    @State private var amountText = ""
    @State private var currencyCode = ""
    @State private var date = Date()
    @State private var categories: [FinancialCategoryRecord] = []
    @State private var categoryID: UUID?
    @State private var errorMessage: String?
    @State private var pendingDuplicate: TransactionDraft?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Amount", text: $amountText)
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("savings-contribution-amount")
                    TextField("Currency", text: $currencyCode)
                        .textInputAutocapitalization(.characters)
                        .accessibilityIdentifier("savings-contribution-currency")
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                    Picker("Savings category", selection: Binding(
                        get: { categoryID ?? categories.first?.id },
                        set: { categoryID = $0 }
                    )) {
                        ForEach(categories) { category in
                            Text(category.name).tag(Optional(category.id))
                        }
                    }
                    .accessibilityIdentifier("savings-contribution-category")
                } footer: {
                    Text("A contribution is recorded as spending in a savings category, so it shows in the register and in the budget the same way any other movement does. The currency defaults to the goal's target currency, or to your primary display currency when the goal has no target.")
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.secondary)
                        if let pendingDuplicate {
                            Button("Record it anyway") {
                                self.pendingDuplicate = nil
                                record(pendingDuplicate, confirmingDuplicate: true)
                            }
                            .accessibilityIdentifier("savings-contribution-keep-both")
                        }
                    }
                }
            }
            .navigationTitle("Contribute to \(goal.name)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Record") { save() }
                        .accessibilityIdentifier("savings-contribution-save")
                }
            }
            .onAppear(perform: loadCategories)
        }
    }

    private func loadCategories() {
        if currencyCode.isEmpty {
            currencyCode = goal.currencyCode ?? (primaryCurrencyCode.isEmpty ? "ZAR" : primaryCurrencyCode)
        }
        guard categories.isEmpty else { return }
        do {
            try FinancialCategoryManagement.seedDefaultsIfNeeded(in: modelContext)
            categories = try FinancialCategoryManagement.all(in: modelContext)
                .filter { $0.kind == .savings && !$0.isArchived }
                .sorted { $0.name < $1.name }
            categoryID = categories.first?.id
        } catch {
            errorMessage = "The savings categories could not be loaded."
        }
    }

    private func save() {
        guard let categoryID else {
            errorMessage = "Choose the savings category this contribution sits in."
            return
        }
        let code = currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else {
            errorMessage = "Enter the currency this contribution is in, for example ZAR."
            return
        }
        guard let amount = try? DecimalAmount(value: amountText, currencyCode: code) else {
            errorMessage = "Enter an amount like 500.00, with no currency symbol."
            return
        }
        let civil = CivilDate(localDate: date)
        let draft = SavingsGoalManagement.contributionDraft(
            goalID: goal.id,
            amount: amount,
            date: civil,
            categoryID: categoryID
        )
        record(draft, confirmingDuplicate: false)
    }

    /// Records the contribution, and offers the register's own keep-both confirmation when the only
    /// objection is that the movement looks like one already recorded. A person recording two
    /// identical contributions on one day gets the same path here that the register gives them
    /// (FIN-11).
    private func record(_ draft: TransactionDraft, confirmingDuplicate: Bool) {
        do {
            try TransactionManagement.create(
                draft,
                confirmDuplicate: confirmingDuplicate,
                accountingDay: accountingDay,
                in: modelContext
            )
            onSaved()
            dismiss()
        } catch {
            // The register's own copy: a closed period says the month is closed rather than a
            // generic failure (FIN-11). A movement that only looks like one already recorded gets
            // the keep-both path instead of a dead end.
            if let transactionError = error as? TransactionError,
               case .possibleDuplicate = transactionError {
                pendingDuplicate = draft
            }
            errorMessage = TransactionCopy.message(for: error)
        }
    }
}
