import SwiftData
import SwiftUI

/// Records a transfer: one movement between two accounts, stored as a linked debit and credit.
/// Each side sits in its own account's currency, so a cross-currency transfer also records what
/// actually arrived and the implied rate as user-entered evidence. A transfer is never income or
/// expense, so it carries no category and does not touch budget-versus-actual.
struct TransferForm: View {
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
