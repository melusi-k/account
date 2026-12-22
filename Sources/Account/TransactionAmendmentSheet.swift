import SwiftData
import SwiftUI

/// The correction path for a completed period. It asks for a reason before anything is written, it
/// edits the movement through exactly the rules an open-period edit uses, and it offers removal as
/// an amendment too, so a wrong movement in history can be dealt with rather than only refused.
struct TransactionAmendmentSheet: View {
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
