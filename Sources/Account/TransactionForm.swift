import SwiftData
import SwiftUI

struct TransactionForm: View {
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
