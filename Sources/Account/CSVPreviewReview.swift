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
    }

    let id = UUID()
    let accountID: UUID
    let accountName: String
    let rows: [Row]
    let excludedRecordNumbers: [Int]
    /// Rows the preview still reported as unresolved when this plan was built. The writer refuses a plan
    /// that carries any, so a future screen change cannot be the only thing standing between an
    /// unresolved row and the store.
    let unresolvedRecordNumbers: [Int]
    /// Duplicate rows the person explicitly kept. A row whose movement already exists in the account is
    /// written only when its record number is here, so a duplicate can never be added quietly.
    let keptDuplicateRecordNumbers: [Int]
}

enum CSVPreviewReviewError: Error {
    case missingCandidate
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
                Text("Edits apply to this preview only. Dates and amounts must still match the formats you chose. Enter an existing spending category by its name or leave it blank to review again.")
            }
        }
        .navigationTitle("Edit record \(recordNumber)")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Apply to preview") {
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
                Text("This is a review only. No transactions have been added.")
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
            ToolbarItem(placement: .cancellationAction) { Button("Back to preview") { dismiss() } }
        }
    }
}
