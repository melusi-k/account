import SwiftData
import SwiftUI

/// The register's sections and its row view (#394). Split out of `TransactionsView.swift` so the
/// screen, its sub-screens and its reads can be read separately. These are the same members,
/// moved: no behaviour changed.
extension TransactionsView {
    var filterSection: some View {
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
    var movementsSection: some View {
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
    var amendmentsSection: some View {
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
}
