import SwiftUI

struct CSVPreviewRowSelection: Identifiable {
    let row: CSVImportPreviewRow
    var id: Int { row.sourceRecordNumber }
}

struct CSVPreviewWriteSet: Identifiable, Sendable {
    struct Row: Identifiable, Sendable {
        let id: Int
        let candidate: CSVImportCandidate
        let existingDuplicateIDs: [UUID]
        let completedPeriod: AccountingPeriod?
        /// FIN-17: what the file said for this row and what the person corrected on it, as canonical
        /// JSON. Carried with the row so the movement keeps its own account of where it came from.
        let sourceValuesJSON: String
    }

    let id = UUID()
    let accountID: UUID
    let accountName: String
    /// FIN-17: the file this plan was built from, by hash and size. The file itself is never kept.
    let source: CSVImportSourceIdentity
    let parserVersion: String
    /// The bank adapter that shaped the rows, when one did.
    let adapterIdentifier: String?
    /// Records the file held, so a batch can say how many of them it imported.
    let rowCount: Int
    let rows: [Row]
    let excludedRecordNumbers: [Int]
    /// Rows the preview still reported as unresolved when this plan was built. The writer refuses a plan
    /// that carries any, so a future screen change cannot be the only thing standing between an
    /// unresolved row and the store.
    let unresolvedRecordNumbers: [Int]
    /// Duplicate rows the person explicitly kept. A row whose movement already exists in the account is
    /// written only when its record number is here, so a duplicate can never be added quietly.
    let keptDuplicateRecordNumbers: [Int]
    /// The account this import creates, when the person is importing into an account they do not have
    /// yet. `accountID` is the identity the account will be written with. The account is created inside
    /// the import's transaction and by nothing else, so a cancel, a rollback or a failure leaves no
    /// account behind; a plan with no draft must name an account that is already in the store.
    var newAccount: NewAccount? = nil

    struct NewAccount: Sendable, Equatable {
        let name: String
        let kind: FinancialAccountKind
        let currencyCode: String
    }
}

enum CSVPreviewReviewError: Error {
    case missingCandidate
    /// The draft no longer knows which file it was read from, so a write set built now could not say
    /// where its entries came from.
    case missingSource
}

struct CSVPreviewRowEditor: View {
    @Environment(\.dismiss) private var dismiss
    let recordNumber: Int
    let fields: [CSVImportField]
    let apply: ([CSVImportField: String]) -> Void
    @State private var values: [CSVImportField: String]

    init(recordNumber: Int, fields: [CSVImportField], initialValues: [CSVImportField: String],
         apply: @escaping ([CSVImportField: String]) -> Void) {
        self.recordNumber = recordNumber
        self.fields = fields
        self.apply = apply
        _values = State(initialValue: initialValues)
    }

    var body: some View {
        Form {
            Section {
                ForEach(fields, id: \.rawValue) { field in
                    TextField(field.rawValue.capitalized, text: Binding(
                        get: { values[field, default: ""] },
                        set: { values[field] = $0 }
                    ))
                    .accessibilityIdentifier("csv.edit.\(field.rawValue)")
                }
            } footer: {
                Text("Edits apply to this import only. Dates and amounts must still match the formats you chose. Enter an existing spending category by its name or leave it blank to review again.")
            }
        }
        .navigationTitle("Edit record \(recordNumber)")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Apply to these rows") {
                    apply(values)
                    dismiss()
                }
                .accessibilityIdentifier("csv.edit.apply")
            }
        }
    }
}

struct CSVPreviewWriteSetView: View {
    @Environment(\.dismiss) private var dismiss
    let plan: CSVPreviewWriteSet

    var body: some View {
        List {
            Section("Selected account") {
                Text(plan.accountName)
                LabeledContent("Rows to import", value: "\(plan.rows.count)")
                LabeledContent("Rows excluded", value: "\(plan.excludedRecordNumbers.count)")
                Text("This is a review only. Nothing has been added yet.")
                    .foregroundStyle(.secondary)
            }
            Section("Write set") {
                ForEach(plan.rows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Record \(row.id): \(row.candidate.descriptionText)")
                        Text("\(row.candidate.date.iso8601) · \(row.candidate.kind.rawValue.capitalized) · \(row.candidate.amount.currencyCode) \(row.candidate.amount.canonicalValue)")
                        if !row.existingDuplicateIDs.isEmpty {
                            Text("Kept as a separate movement after duplicate review.")
                        }
                        if let period = row.completedPeriod {
                            Text("Affects completed period \(period.startDate.iso8601) to \(period.endDate.iso8601).")
                        }
                    }
                    .accessibilityIdentifier("csv.review.row.\(row.id)")
                }
            }
            if !plan.excludedRecordNumbers.isEmpty {
                Section("Excluded") {
                    ForEach(plan.excludedRecordNumbers, id: \.self) { Text("Record \($0)") }
                }
            }
        }
        .navigationTitle("Review write set")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Back to the rows") { dismiss() } }
        }
    }
}
