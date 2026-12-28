import SwiftData
import SwiftUI

/// FIN-19 (issue #94): the accounts money is held in, and what they hold according to the activity
/// the user recorded. No bank connection is involved anywhere: every figure on this screen is a
/// calculation, and it says so.
struct AccountsView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(sort: [SortDescriptor(\FinancialAccountRecord.name)])
    private var accounts: [FinancialAccountRecord]

    @State private var showingForm = false
    @State private var editing: FinancialAccountRecord?
    @State private var renaming: FinancialAccountRecord?
    @State private var renameText = ""
    @State private var errorMessage: String?
    @AppStorage("primaryCurrencyCode") private var primaryCurrencyCode = ""

    var body: some View {
        List {
            Section {
                if activeAccounts.isEmpty {
                    Text("No accounts yet. Add the cash or bank accounts you want to track.")
                        .foregroundStyle(.secondary)
                }
                ForEach(activeAccounts) { account in
                    row(account)
                }
            } header: {
                Text("Accounts")
            } footer: {
                Text("Every balance here is calculated from the opening balance and the movements you recorded. Nothing is read from a bank.")
            }

            if !archivedAccounts.isEmpty {
                Section("Archived") {
                    ForEach(archivedAccounts) { account in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(account.name)
                            Text("Archived. Its movements keep this account's name and history.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Restore") {
                                perform { try FinancialAccountManagement.restore(id: account.id, in: modelContext) }
                            }
                            .tint(.blue)
                            Button(role: .destructive) {
                                perform { try FinancialAccountManagement.delete(id: account.id, in: modelContext) }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Accounts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editing = nil
                    showingForm = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add account")
            }
        }
        .sheet(isPresented: $showingForm) {
            AccountForm(existing: editing, defaultCurrencyCode: preferredCurrency) { message in
                errorMessage = message
            }
        }
        .alert("Account", isPresented: renamePresented) {
            TextField("Name", text: $renameText)
            Button("Save") { commitRename() }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert("Accounts", isPresented: errorPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: Rows

    private func row(_ account: FinancialAccountRecord) -> some View {
        let balance = try? FinancialAccountManagement.balance(id: account.id, in: modelContext)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(account.name)
                Spacer()
                if let balance, !balance.hasNothingToShow {
                    Text(balance.calculated.formatted(.currency(code: balance.currencyCode)))
                } else {
                    Text("Nothing recorded")
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 6) {
                Text(account.kind == .cash ? "Cash" : "Bank")
                Text(account.currencyCode)
                if let date = account.openingBalanceDateISO {
                    Text("opening balance \(date)")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if let balance {
                Text(balance.hasOpeningBalance
                     ? "Calculated from the opening balance and recorded activity."
                     : "Sum of recorded activity. No opening balance recorded.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if balance.movementsBeforeOpeningBalance > 0 {
                    Text("\(balance.movementsBeforeOpeningBalance) movement(s) before the opening balance are not counted.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                perform { try FinancialAccountManagement.archive(id: account.id, in: modelContext) }
            } label: {
                Label("Archive", systemImage: "archivebox")
            }
            Button {
                editing = account
                showingForm = true
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            .tint(.blue)
            Button {
                renaming = account
                renameText = account.name
            } label: {
                Label("Rename", systemImage: "character.cursor.ibeam")
            }
            .tint(.gray)
        }
    }

    // MARK: Derived

    private var activeAccounts: [FinancialAccountRecord] {
        accounts.filter { !$0.isArchived }
    }

    private var archivedAccounts: [FinancialAccountRecord] {
        accounts.filter(\.isArchived)
    }

    private var preferredCurrency: String {
        primaryCurrencyCode.isEmpty ? "ZAR" : primaryCurrencyCode
    }

    private var renamePresented: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private var errorPresented: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func commitRename() {
        guard let target = renaming else { return }
        let newName = renameText
        renaming = nil
        perform { try FinancialAccountManagement.rename(id: target.id, to: newName, in: modelContext) }
    }

    private func perform(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            errorMessage = AccountCopy.message(for: error)
        }
    }
}

// MARK: - Form

/// The one form for adding or editing an account. It is shared with the CSV import, which offers it
/// when there is no account to import into, so a first-time person never has to leave the flow.
struct AccountForm: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let existing: FinancialAccountRecord?
    let defaultCurrencyCode: String
    /// Prefilled for a new account only, and only as an editable starting value.
    var suggestedName: String? = nil
    /// Reports the account that was saved, so a caller can select it.
    var onSaved: ((UUID) -> Void)? = nil
    let onError: (String) -> Void

    @State private var name = ""
    @State private var kind: FinancialAccountKind = .bank
    @State private var currencyCode = ""
    @State private var openingBalanceText = ""
    @State private var hasOpeningDate = false
    @State private var openingDate = Date()
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    Picker("Kind", selection: $kind) {
                        Text("Bank").tag(FinancialAccountKind.bank)
                        Text("Cash").tag(FinancialAccountKind.cash)
                    }
                    .pickerStyle(.segmented)
                    Picker("Currency", selection: $currencyCode) {
                        ForEach(CurrencyPrecision.supportedCodes, id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }
                    .disabled(existing != nil)
                } footer: {
                    Text("An account holds one currency. Movements in another currency cannot be filed to it, which is what keeps its balance a simple sum.")
                }

                Section {
                    TextField("Opening balance", text: $openingBalanceText)
                        .keyboardType(.decimalPad)
                    Toggle("Dated opening balance", isOn: $hasOpeningDate)
                    if hasOpeningDate {
                        DatePicker("As at", selection: $openingDate, displayedComponents: .date)
                    }
                } footer: {
                    Text("An opening balance is what the account held on a date. Leave it empty if you do not know: the balance is then the sum of what you have recorded, and it is labelled that way.")
                }
            }
            .navigationTitle(existing == nil ? "Add account" : "Edit account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        currencyCode = existing?.currencyCode ?? defaultCurrencyCode
        name = Self.initialName(existing: existing?.name, suggested: suggestedName)
        guard let existing else { return }
        kind = existing.kind ?? .bank
        openingBalanceText = existing.openingBalanceCanonical ?? ""
        if let iso = existing.openingBalanceDateISO, let date = try? CivilDate(iso8601: iso) {
            hasOpeningDate = true
            openingDate = IncomeDates.date(from: date)
        }
    }

    /// What the name field starts as: the account's own name when editing, otherwise the suggestion
    /// the caller offered, otherwise empty. It is only a starting value in a field a person edits.
    static func initialName(existing: String?, suggested: String?) -> String {
        if let existing { return existing }
        return suggested ?? ""
    }

    private func save() {
        do {
            let amount = try AccountCopy.amount(from: openingBalanceText, currencyCode: currencyCode)
            let civilDate = hasOpeningDate ? IncomeDates.civil(from: openingDate) : nil
            if let existing {
                try FinancialAccountManagement.rename(id: existing.id, to: name, in: modelContext)
                try FinancialAccountManagement.setOpeningBalance(
                    id: existing.id,
                    amount: amount,
                    date: civilDate,
                    in: modelContext
                )
                onSaved?(existing.id)
            } else {
                let created = try FinancialAccountManagement.create(
                    name: name,
                    kind: kind,
                    currencyCode: currencyCode,
                    openingBalance: amount,
                    openingBalanceDate: civilDate,
                    in: modelContext
                )
                onSaved?(created.id)
            }
            dismiss()
        } catch {
            onError(AccountCopy.message(for: error))
            dismiss()
        }
    }
}

// MARK: - Copy

enum AccountCopy {
    /// Entered text to an amount. Blank stays absent, because an account with no opening balance is
    /// a real state and zero would be a wrong one.
    static func amount(from text: String, currencyCode: String) throws -> DecimalAmount? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch CurrencyPrecision.validate(trimmed, currencyCode: currencyCode) {
        case .success(let amount):
            return amount
        case .failure(.ambiguousSeparator):
            throw FinancialAccountError.ambiguousAmountSeparator
        case .failure:
            throw FinancialAccountError.invalidAmountText
        }
    }

    static func message(for error: Error) -> String {
        guard let error = error as? FinancialAccountError else {
            return "That could not be saved. Nothing was changed."
        }
        switch error {
        case .nameRequired:
            return "Give the account a name."
        case .nameTooLong(max: let max):
            return "Keep the name under \(max) characters."
        case .duplicateName(let name):
            return "There is already an account called \(name)."
        case .accountNotFound:
            return "That account no longer exists."
        case .accountArchived:
            return "That account is archived, so it cannot take a new movement. Restore it first."
        case .unsupportedCurrency(let code):
            return "\(code) is not a currency this app supports."
        case .openingBalanceNeedsADate:
            return "An opening balance needs the date it was true on."
        case .openingBalanceDateWithoutBalance:
            return "An opening date without an opening balance says nothing. Add the amount or clear the date."
        case .ambiguousAmountSeparator:
            return CurrencyPrecision.ambiguousSeparatorGuidance
        case .invalidAmountText:
            return "Enter an amount like 1200.00, with no currency symbol."
        case .accountInUse(let count):
            return "This account has \(count) recorded movement(s), so it is archived rather than deleted; its history stays."
        }
    }
}
