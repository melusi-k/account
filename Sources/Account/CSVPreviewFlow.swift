import CryptoKit
import Foundation
import SwiftData
import SwiftUI
import Synchronization
import UIKit
import UniformTypeIdentifiers

/// FIN-17 draft. Regular builds stop at review; only an isolated debug sample can write.
struct CSVPreviewFlow: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @AppStorage("accountingDay") private var accountingDay = 1
    @Query(filter: #Predicate<FinancialAccountRecord> { !$0.isArchived }, sort: \FinancialAccountRecord.name)
    private var accounts: [FinancialAccountRecord]

    @State private var showingPicker = false
    @State private var reading: Task<Void, Never>?
    @State private var reviewing: Task<Void, Never>?
    @State private var records: [CSVParsedRecord] = []
    @State private var sourceIdentity: CSVImportSourceIdentity?
    @State private var columnCount = 0
    @State private var useVersionedExport = false
    @State private var mapping = CSVColumnMapping()
    @State private var accountID: UUID?
    @State private var useAccountCurrency = false
    @State private var preview: CSVImportPreview?
    @State private var error: String?
    @State private var overrides: [Int: [CSVImportField: String]] = [:]
    @State private var repairDrafts: [String: String] = [:]
    @State private var includedDuplicates: Set<Int> = []
    @State private var excludedRows: Set<Int> = []
    @State private var editingRow: CSVPreviewRowSelection?
    @State private var reviewedPlan: CSVPreviewWriteSet?
    @State private var inferenceQuestions: [CSVImportField] = []
    @State private var inferenceNotes: [CSVImportField: String] = [:]
    @State private var inferenceFindings: [CSVColumnFinding] = []
    @State private var showingAccountForm = false
    @State private var suggestedAccountName: String?
    @AppStorage("primaryCurrencyCode") private var primaryCurrencyCode = ""
    #if DEBUG
    @State private var fixtureContainer: ModelContainer?
    #endif

    private struct AccountChoice: Identifiable {
        let id: UUID
        let name: String
        let currencyCode: String
    }

    private var accountChoices: [AccountChoice] {
        #if DEBUG
        if fixtureContainer != nil { return [AccountChoice(id: Self.fixtureAccountID, name: "Everyday", currencyCode: "ZAR")] }
        #endif
        return accounts.map { AccountChoice(id: $0.id, name: $0.name, currencyCode: $0.currencyCode) }
    }

    private var selectedAccount: AccountChoice? { accountChoices.first { $0.id == accountID } }

    /// The categories a default may use: active, and permitted for an expense or refund, which is
    /// the only kind that needs one.
    private var categories: [FinancialCategoryRecord] {
        ((try? FinancialCategoryManagement.selectable(in: context, for: .expenseTransaction)) ?? [])
    }

    #if DEBUG
    private static let fixtureAccountID = UUID(uuidString: "10000000-0000-4000-8000-000000000001")!
    private static let fixtureCategoryID = UUID(uuidString: "10000000-0000-4000-8000-000000000002")!
    private static let fixtureDuplicateID = UUID(uuidString: "10000000-0000-4000-8000-000000000003")!
    private var csvCaptureFixture: Bool { ProcessInfo.processInfo.arguments.contains("-csvCaptureFixture") || fixtureCommitEnabled }
    private var fixtureCommitEnabled: Bool { ProcessInfo.processInfo.arguments.contains("-csvFixtureCommit") }
    /// The capture lane that imports into the app's own store instead of the synthetic one, so the
    /// receipt it captures is a real import into a real account.
    private var realStoreSample: Bool { ProcessInfo.processInfo.arguments.contains("-csvRealStoreSample") }
    /// The capture lane that shows the auto-mapped open state, rather than driving the controls.
    private var autoMapFixture: Bool { ProcessInfo.processInfo.arguments.contains("-csvCaptureAutoMap") }
    #endif

    var body: some View {
        List {
            Section {
                Button("Choose CSV") { showingPicker = true }
                    .accessibilityIdentifier("csv.choose")
                #if DEBUG
                if csvCaptureFixture {
                    Button("Load sample CSV", action: readCaptureFixture)
                        .accessibilityIdentifier("csv.capture.load-fixture")
                }
                if autoMapFixture {
                    Button("Load statement sample", action: readStatementCaptureFixture)
                        .accessibilityIdentifier("csv.capture.load-statement")
                }
                #endif
                if reading != nil { ProgressView("Reading CSV") }
                if let error { Text(error).foregroundStyle(.secondary).accessibilityIdentifier("csv.error") }
            } footer: {
                Text("Your file stays where it is. Its contents are read on this device and cleared when you close this screen. You review every row before anything is added.")
            }
            if !inferenceFindings.isEmpty {
                Section("Found in your file") {
                    if mapping.skipLeadingRecords > 0 {
                        Text("Records 1 to \(mapping.skipLeadingRecords) are a preamble, not part of the table.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(inferenceFindings) { finding in
                        LabeledContent(finding.title, value: finding.detail)
                    }
                }
            }
            if !inferenceQuestions.isEmpty {
                Section("Needs your answer") {
                    ForEach(inferenceQuestions, id: \.rawValue) { field in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(field.label)
                            if let note = inferenceNotes[field] {
                                Text(note).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Text("The columns and formats below are where you answer these, and you can change anything the importer read correctly as well.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if !records.isEmpty {
                mappingSection
                Section {
                    Button("Check every row", action: buildPreview)
                        .accessibilityIdentifier("csv.preview")
                        .disabled(reading != nil || reviewing != nil || selectedAccount == nil)
                    if reviewing != nil { ProgressView("Checking rows") }
                }
            }
            if let preview {
                Section("Rows") {
                    ForEach(CSVImportRowStatus.allCases, id: \.rawValue) { status in
                        LabeledContent(status.label, value: "\(preview.count(of: status))")
                    }
                    if preview.rows.isEmpty { Text("There are no data rows after the header.") }
                    if !preview.unresolvedRows.isEmpty {
                        Text("Correct, keep or exclude each flagged row before reviewing the write set.")
                        .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("Review write set") { reviewWriteSet(preview) }
                        .disabled(!preview.canCommit)
                        .accessibilityIdentifier("csv.review-write-set")
                }
                Section("Source rows") {
                    ForEach(preview.rows, id: \.sourceRecordNumber) { row in
                        NavigationLink {
                            rowDetails(row)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.headline(mapping: mapping)).lineLimit(2)
                                Text(row.subtitle(mapping: mapping))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Text("Record \(row.sourceRecordNumber) · \(row.status.label)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if let issue = row.primaryIssue {
                                    Text(issue.explanation)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if overrides[row.sourceRecordNumber] != nil {
                                    Text("Changed for this import")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .accessibilityIdentifier("csv.row.\(row.sourceRecordNumber)")
                        // The repair sits on the row it settles, so a file with many flagged rows is
                        // worked through here instead of one detail screen at a time.
                        repairControl(for: row)
                    }
                }
                if !rowsMissingCategory(in: preview).isEmpty {
                    bulkCategorySection(preview)
                }
            }
        }
        .navigationTitle("Import from a CSV")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { clearDraft(); dismiss() }
            }
        }
        .sheet(isPresented: $showingPicker) {
            CSVOpenPicker { url in
                showingPicker = false
                if let url { read(url) }
            }
        }
        .sheet(item: $editingRow) { selected in
            NavigationStack {
                CSVPreviewRowEditor(
                    recordNumber: selected.id,
                    fields: CSVImportField.allCases.filter { !mapping.unusedFields.contains($0) },
                    initialValues: editableValues(for: selected.row)
                ) { changes in
                    overrides[selected.id] = changes
                    includedDuplicates.remove(selected.id)
                    excludedRows.remove(selected.id)
                    buildPreview()
                }
            }
        }
        .sheet(item: $reviewedPlan) { plan in
            NavigationStack {
                #if DEBUG
                if fixtureCommitEnabled, let fixtureContainer {
                    CSVImportConfirmView(plan: plan, accountingDay: accountingDay, container: fixtureContainer,
                                         sample: true, clearSource: discardDraftAfterImport)
                } else {
                    CSVImportConfirmView(plan: plan, accountingDay: accountingDay, container: context.container,
                                         sample: false, clearSource: discardDraftAfterImport)
                }
                #else
                CSVImportConfirmView(plan: plan, accountingDay: accountingDay, container: context.container,
                                     sample: false, clearSource: discardDraftAfterImport)
                #endif
            }
        }
        .sheet(isPresented: $showingAccountForm, onDismiss: selectAccountAfterForm) {
            AccountForm(existing: nil,
                        defaultCurrencyCode: primaryCurrencyCode.isEmpty ? "ZAR" : primaryCurrencyCode,
                        suggestedName: suggestedAccountName,
                        onSaved: { id in accountID = id },
                        onError: { message in error = message })
        }
        .onChange(of: mapping) { _, _ in resetDecisions() }
        .onChange(of: accountID) { _, newValue in
            // A file with no currency column is read in the account's currency, which is the one
            // fact the chosen account settles. The toggle stays there to turn it off.
            useAccountCurrency = newValue != nil && mapping.columnByField[.currency] == nil
            resetDecisions()
        }
        .onChange(of: useAccountCurrency) { _, _ in resetDecisions() }
    }

    private var mappingSection: some View {
        Section("Map columns") {
            Picker("Match against account", selection: $accountID) {
                Text("Choose an account").tag(UUID?.none)
                ForEach(accountChoices) { account in
                    Text("\(account.name) (\(account.currencyCode))").tag(Optional(account.id))
                }
            }
            .accessibilityIdentifier("csv.account")
            if accountChoices.isEmpty {
                Text("Add a financial account to import into. Duplicate checking and the account's currency both come from it.")
                Button("Add account") { showingAccountForm = true }
                    .accessibilityIdentifier("csv.add-account")
            }
            if let selectedAccount {
                Toggle("Use \(selectedAccount.currencyCode) when a row has no currency", isOn: $useAccountCurrency)
                Text("This account holds \(selectedAccount.currencyCode), fixed when the account was created. A row in another currency is refused rather than converted.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if records.first?.fields == CSVTransactionExport.header {
                if useVersionedExport {
                    Text("Using account’s v1 export format. Choose the account receiving these rows above.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Use custom mapping instead") {
                        useVersionedExport = false
                        mapping = CSVColumnMapping()
                        resetDecisions()
                    }
                } else {
                    Button("Use account export mapping", action: useAccountExport)
                        .accessibilityIdentifier("csv.use-account-export")
                }
            }
            Toggle("First record contains column names", isOn: $mapping.hasHeaderRow)
                .disabled(useVersionedExport)
                .accessibilityIdentifier("csv.header")
            if !useVersionedExport, mapping.hasHeaderRow, let first = records.first {
                Button("Suggest columns from headings") {
                    let proposed = CSVColumnMapping.suggested(headers: first.fields)
                    mapping.columnByField = proposed.columnByField
                    mapping.amountConvention = proposed.amountConvention
                    clearUnusedColumns()
                }
                .accessibilityIdentifier("csv.suggest")
            }
            Stepper(value: $mapping.skipLeadingRecords, in: 0...max(0, records.count - 1)) {
                LabeledContent("Skip lines before the table", value: "\(mapping.skipLeadingRecords)")
            }
            .disabled(useVersionedExport || records.count < 2)
            .accessibilityIdentifier("csv.skip")
            if mapping.skipLeadingRecords > 0 {
                Text("Records 1 to \(mapping.skipLeadingRecords) are left out of the rows.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Picker("Amount format", selection: $mapping.amountConvention) {
                Text("Signed amount").tag(CSVAmountConvention.signedAmount)
                Text("Separate debit and credit").tag(CSVAmountConvention.debitAndCredit)
                Text("Unsigned amount with a type").tag(CSVAmountConvention.unsignedAmountWithKind)
            }
            .onChange(of: mapping.amountConvention) { _, _ in clearUnusedColumns() }
            if mapping.amountConvention == .unsignedAmountWithKind {
                Picker("Type for missing values", selection: $mapping.defaultKind) {
                    Text("Use the type column").tag(TransactionKind?.none)
                    Text("Income").tag(Optional(TransactionKind.income))
                    Text("Expense").tag(Optional(TransactionKind.expense))
                }
            }
            Picker("Date format", selection: $mapping.dateFormat) {
                ForEach(CSVDateFormat.allCases, id: \.rawValue) { format in
                    Text(format.example).tag(format)
                }
            }
            Picker("Decimals", selection: $mapping.decimalConvention) {
                Text("Dot: 12.34").tag(CSVDecimalConvention.dotDecimalPoint)
                Text("Comma: 12,34").tag(CSVDecimalConvention.commaDecimalPoint)
            }
            Picker("Category when a row has none", selection: $mapping.defaultCategoryLabel) {
                Text("Ask me per row").tag(String?.none)
                ForEach(categories, id: \.id) { category in
                    Text(category.name).tag(Optional(category.name))
                }
            }
            .accessibilityIdentifier("csv.default-category")
            ForEach(CSVImportField.allCases.filter { !mapping.unusedFields.contains($0) }, id: \.rawValue) { field in
                Picker(field.label + (mapping.requiredFields.contains(field) ? " (required)" : ""), selection: column(for: field)) {
                    Text("Not mapped").tag(Int?.none)
                    ForEach(0..<columnCount, id: \.self) { index in
                        Text(columnLabel(index)).tag(Optional(index))
                    }
                }
                .accessibilityIdentifier("csv.column.\(field.rawValue)")
            }
        }
    }

    private func rowDetails(_ selection: CSVImportPreviewRow) -> some View {
        // Re-read the row from the live preview, so a repair applied here shows its result here rather
        // than on a copy taken when the row was opened.
        let row = preview?.rows.first { $0.sourceRecordNumber == selection.sourceRecordNumber } ?? selection
        return List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.headline(mapping: mapping)).font(.headline)
                    Text(row.subtitle(mapping: mapping)).font(.subheadline).foregroundStyle(.secondary)
                    Text("Record \(row.sourceRecordNumber) · \(row.status.label)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            repairSection(for: row)
            Section("Row decision") {
                Button("Edit values for this import") { editingRow = CSVPreviewRowSelection(row: row) }
                if row.status == .possibleDuplicate {
                    if includedDuplicates.contains(row.sourceRecordNumber) {
                        Text("Keep this row as a separate movement.")
                        Button("Undo keep decision") { updateDecision(row, keep: false, exclude: false) }
                    } else {
                        Button("Keep as a separate movement") { updateDecision(row, keep: true, exclude: false) }
                    }
                }
                if row.status == .excluded {
                    Button("Review row again") { updateDecision(row, keep: false, exclude: false) }
                } else {
                    Button("Exclude this row") { updateDecision(row, keep: false, exclude: true) }
                }
                if overrides[row.sourceRecordNumber] != nil {
                    Button("Restore original mapped values") {
                        overrides.removeValue(forKey: row.sourceRecordNumber)
                        updateDecision(row, keep: false, exclude: false)
                    }
                }
            }
            Section("Result") {
                LabeledContent("Status", value: row.status.label)
                if let candidate = row.candidate {
                    LabeledContent("Date", value: candidate.date.iso8601)
                    LabeledContent("Amount", value: "\(candidate.amount.currencyCode) \(candidate.amount.canonicalValue)")
                    LabeledContent("Type", value: candidate.kind.rawValue.capitalized)
                }
                if !row.duplicateIDs.isEmpty {
                    Text("\(row.duplicateIDs.count) existing movements on the selected account match the row. A match does not prove it is a duplicate.")
                }
                if !row.sourceIdentityIDs.isEmpty {
                    Text("This file was imported before, and record \(row.sourceRecordNumber) is already on the selected account. Keeping this row would add it a second time.")
                }
                if let issue = row.primaryIssue {
                    Text(issue.explanation)
                }
                if row.additionalIssueCount > 0 {
                    Text("\(row.additionalIssueCount) further problem\(row.additionalIssueCount == 1 ? "" : "s") follow from this one.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Original cells") {
                ForEach(row.rawFields.indices, id: \.self) { index in
                    LabeledContent(columnLabel(index), value: row.rawFields[index].isEmpty ? "Empty" : row.rawFields[index])
                }
            }
        }
        .navigationTitle(row.headline(mapping: mapping))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func editableValues(for row: CSVImportPreviewRow) -> [CSVImportField: String] {
        var values = overrides[row.sourceRecordNumber] ?? [:]
        for field in CSVImportField.allCases where values[field] == nil {
            guard let column = mapping.column(for: field), row.rawFields.indices.contains(column) else { continue }
            values[field] = row.rawFields[column]
        }
        return values
    }

    private func updateDecision(_ row: CSVImportPreviewRow, keep: Bool, exclude: Bool) {
        let number = row.sourceRecordNumber
        if keep { includedDuplicates.insert(number) } else { includedDuplicates.remove(number) }
        if exclude { excludedRows.insert(number) } else { excludedRows.remove(number) }
        buildPreview()
    }

    // MARK: - Repairing a row in place

    private func rowsMissingCategory(in preview: CSVImportPreview) -> [CSVImportPreviewRow] {
        CSVRowRepairs.rowsMissingCategory(in: preview)
    }

    /// The bulk route for a statement where many expenses carry no category at all. It covers only the
    /// rows whose category cell was empty, and each of those stays individually correctable afterwards.
    private func bulkCategorySection(_ preview: CSVImportPreview) -> some View {
        let rows = rowsMissingCategory(in: preview)
        return Section("Rows without a category") {
            Text("\(rows.count) row\(rows.count == 1 ? "" : "s") here \(rows.count == 1 ? "has" : "have") no category. Apply one to \(rows.count == 1 ? "it" : "them"), then correct any row that needs a different one. Nothing is written until you review the write set.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Menu {
                ForEach(categories, id: \.id) { category in
                    Button(category.name) { applyBulkCategory(category.name, to: rows) }
                }
            } label: {
                Label("Apply a category to the \(rows.count) row\(rows.count == 1 ? "" : "s") without one", systemImage: "tag")
            }
            .accessibilityIdentifier("csv.bulk-category")
        }
    }

    /// The one control that settles the fault this row actually has. Nothing else is offered here, so a
    /// row is fixed one fault at a time.
    @ViewBuilder
    private func repairControl(for row: CSVImportPreviewRow) -> some View {
        switch CSVRowRepair.forRow(row) {
        case .category(_):
            Menu {
                ForEach(categories, id: \.id) { category in
                    Button(category.name) { applyRepair(.category, value: category.name, to: row) }
                }
            } label: {
                Label("Choose a category for this row", systemImage: "tag")
            }
            .accessibilityIdentifier("csv.row.\(row.sourceRecordNumber).category")
        case .amount:
            cellControl(row: row, field: .amount, title: "Amount")
        case .date:
            cellControl(row: row, field: .date, title: "Date")
        case .fullSheet:
            EmptyView()
        }
    }

    /// The repair on the row detail screen, where there is room to say what the file wrote.
    @ViewBuilder
    private func repairSection(for row: CSVImportPreviewRow) -> some View {
        let repair = CSVRowRepair.forRow(row)
        if repair == .fullSheet {
            EmptyView()
        } else {
            Section("Fix this row") {
                repairControl(for: row)
                Text(repairHint(repair))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func repairHint(_ repair: CSVRowRepair) -> String {
        switch repair {
        case .category(_):
            return "This sets the category for this row only. The file gave the row none."
        case .amount:
            return "The amount did not read. Type it as the file should have written it; only this row changes."
        case .date:
            return "The date did not read. Type it in the format the mapping declares; only this row changes."
        case .fullSheet:
            return ""
        }
    }

    private func cellControl(row: CSVImportPreviewRow, field: CSVImportField, title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField(title, text: draftBinding(row, field: field))
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(field == .amount ? .decimalPad : .numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("csv.row.\(row.sourceRecordNumber).\(field.rawValue)Field")
                Button("Use it") {
                    applyRepair(field, value: repairDrafts[draftKey(row, field: field)] ?? "", to: row)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("csv.row.\(row.sourceRecordNumber).\(field.rawValue)Apply")
            }
            if let written = row.cell(field, mapping: mapping) {
                Text("The file wrote \(written). Nothing changes unless you type a replacement.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func draftKey(_ row: CSVImportPreviewRow, field: CSVImportField) -> String {
        "\(row.sourceRecordNumber)-\(field.rawValue)"
    }

    private func draftBinding(_ row: CSVImportPreviewRow, field: CSVImportField) -> Binding<String> {
        Binding(
            get: { repairDrafts[draftKey(row, field: field)] ?? "" },
            set: { repairDrafts[draftKey(row, field: field)] = $0 }
        )
    }

    /// Applies one repair to one row. The override replaces that cell for that row only, so a value the
    /// file did provide is changed only when the person types a replacement, and the preview is rebuilt
    /// at once so the row shows its new status where it was repaired.
    private func applyRepair(_ field: CSVImportField, value: String, to row: CSVImportPreviewRow) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        overrides[row.sourceRecordNumber, default: [:]][field] = text
        repairDrafts[draftKey(row, field: field)] = ""
        buildPreview()
    }

    private func applyBulkCategory(_ label: String, to rows: [CSVImportPreviewRow]) {
        overrides = CSVRowRepairs.applying(categoryLabel: label, to: rows, overrides: overrides)
        buildPreview()
    }

    private func reviewWriteSet(_ preview: CSVImportPreview) {
        guard let account = selectedAccount, preview.canCommit else { return }
        do {
            let reader: ModelContext
            #if DEBUG
            if let fixtureContainer { reader = ModelContext(fixtureContainer) }
            else { reader = context }
            #else
            reader = context
            #endif
            var completedByPeriod: [CivilDate: Bool] = [:]
            let rows = try preview.writeSet.map { row -> CSVPreviewWriteSet.Row in
                guard let candidate = row.candidate else { throw CSVPreviewReviewError.missingCandidate }
                let period = try TransactionRules.period(containing: candidate.date, accountingDay: accountingDay)
                let isCompleted: Bool
                if let cached = completedByPeriod[period.startDate] {
                    isCompleted = cached
                } else {
                    isCompleted = try IncomeManagement.isCompleted(period, in: reader)
                    completedByPeriod[period.startDate] = isCompleted
                }
                return CSVPreviewWriteSet.Row(
                    id: row.sourceRecordNumber,
                    candidate: candidate,
                    existingDuplicateIDs: row.duplicateIDs,
                    completedPeriod: isCompleted ? period : nil,
                    sourceValuesJSON: CSVImportProvenance.json(
                        rawFields: row.rawFields,
                        corrections: overrides[row.sourceRecordNumber] ?? [:]
                    )
                )
            }
            guard let source = sourceIdentity else { throw CSVPreviewReviewError.missingSource }
            reviewedPlan = CSVPreviewWriteSet(accountID: account.id, accountName: account.name,
                source: source, parserVersion: CSVImportProvenance.parserVersion, adapterIdentifier: nil,
                rowCount: records.count, rows: rows,
                excludedRecordNumbers: preview.rows.filter { $0.status == .excluded }.map(\.sourceRecordNumber),
                // Carried so the writer can refuse on its own terms rather than trusting this screen.
                unresolvedRecordNumbers: preview.rows
                    .filter { $0.status == .needsReview || $0.status == .invalid }
                    .map(\.sourceRecordNumber),
                keptDuplicateRecordNumbers: preview.writeSet
                    .filter { !$0.duplicateIDs.isEmpty }
                    .map(\.sourceRecordNumber))
        } catch {
            self.error = "The write set could not be checked against the current account. Check the rows again."
        }
    }

    private func resetDecisions() {
        overrides = [:]
        includedDuplicates = []
        excludedRows = []
        editingRow = nil
        reviewedPlan = nil
        clearPreview()
    }

    private func columnLabel(_ index: Int) -> String {
        let base = "Column \(index + 1)"
        guard mapping.hasHeaderRow, let header = records.first?.fields, header.indices.contains(index),
              !header[index].isEmpty else { return base }
        return "\(base): \(String(header[index].prefix(80)))"
    }

    private func column(for field: CSVImportField) -> Binding<Int?> {
        Binding(get: { mapping.columnByField[field] }, set: { mapping.columnByField[field] = $0 })
    }

    private func clearUnusedColumns() {
        for field in mapping.unusedFields { mapping.columnByField[field] = nil }
        if mapping.amountConvention != .unsignedAmountWithKind { mapping.defaultKind = nil }
    }

    /// Maps the file itself before asking anything. Header names first, then the values in each
    /// column, then the one account when there is only one. Whatever is left over is shown as a
    /// question, and every control below stays available to change the answer.
    private func applyInference() {
        #if DEBUG
        // The manual capture lane drives the controls on purpose, so it keeps them unchanged. The
        // auto-map lane asks for the inference, which is what a person meets.
        if csvCaptureFixture && !autoMapFixture { return }
        #endif
        guard !records.isEmpty else {
            inferenceQuestions = []
            inferenceNotes = [:]
            inferenceFindings = []
            return
        }
        let inference = CSVColumnInference.infer(records)
        mapping = inference.mapping
        inferenceQuestions = inference.questions
        inferenceNotes = inference.notes
        inferenceFindings = inference.findings
        // A name the statement states about itself, offered as a starting value in the account form
        // and never used as anything else. The account number is never read.
        suggestedAccountName = CSVStatementPreamble.accountDescription(in: records)
        if accountID == nil {
            accountID = CSVImportSetup.initialAccountID(choices: accountChoices.map(\.id))
        }
    }

    /// After the account form closes, keep a selection that still exists and otherwise take the only
    /// account there is. A person who had no account before the form has exactly one after it.
    private func selectAccountAfterForm() {
        accountID = CSVImportSetup.accountAfterChoosing(choices: accountChoices.map(\.id), current: accountID)
    }

    private func clearDraft() {
        reading?.cancel()
        reading = nil
        resetDecisions()
        inferenceQuestions = []
        inferenceNotes = [:]
        inferenceFindings = []
        suggestedAccountName = nil
        records = []
        columnCount = 0
        mapping = CSVColumnMapping()
        useVersionedExport = false
        #if DEBUG
        fixtureContainer = nil
        #endif
    }

    private func discardDraftAfterImport() {
        // Keep the outcome sheet open for Files export, but drop file and review working data.
        clearPreview()
        records = []
        sourceIdentity = nil
        columnCount = 0
        overrides = [:]
        includedDuplicates = []
        excludedRows = []
    }

    #if DEBUG
    #if DEBUG
    /// A synthetic statement of the shape a bank export has: a preamble, no header row, month-name
    /// dates, and an amount column with a running balance beside it. No real statement is involved.
    private func readStatementCaptureFixture() {
        clearDraft()
        reading = Task {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
            defer { try? FileManager.default.removeItem(at: url) }
            do {
                let fixture = """
                Statement Enquiry:
                Account Number :,0000000000
                Account Description :,Everyday
                Statement Number:,1
                01Mar2026,Coffee beans,-12.50,1200.00
                02Mar2026,Salary,1500.00,2700.00
                03Mar2026,Tea,-25.00,2675.00
                """
                try Data(fixture.utf8).write(to: url)
                let result = try await CSVPreviewSource.read(url)
                try Task.checkCancellation()
                if realStoreSample {
                    // The real-store capture lane: no synthetic container, and one spending category so an
                    // expense row can be resolved exactly as a person would resolve it.
                    try Self.ensureCaptureCategory(in: context)
                } else {
                    fixtureContainer = try Self.makeFixtureContainer()
                }
                records = result.records
                sourceIdentity = result.identity
                columnCount = result.records.map { $0.fields.count }.max() ?? 0
                applyInference()
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled else { return }
                self.error = CSVPreviewSource.message(for: error)
            }
            reading = nil
        }
    }
    #endif

    #endif

    private func clearPreview() {
        reviewing?.cancel()
        reviewing = nil
        preview = nil
        error = nil
    }

    private func read(_ url: URL) {
        clearDraft()
        reading = Task {
            do {
                let result = try await CSVPreviewSource.read(url)
                try Task.checkCancellation()
                records = result.records
                sourceIdentity = result.identity
                columnCount = result.records.map { $0.fields.count }.max() ?? 0
                if result.records.isEmpty { error = "This file has no CSV records. Choose another file." }
                applyInference()
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled else { return }
                self.error = CSVPreviewSource.message(for: error)
            }
            reading = nil
        }
    }

    private func useAccountExport() {
        do {
            let decoded = try CSVTransactionExport.prepareForReimport(records)
            useVersionedExport = true
            mapping = decoded.mapping
            resetDecisions()
        } catch {
            self.error = "This file has an unknown account CSV version or does not match its export format. Use the original export or map the columns manually."
        }
    }

    #if DEBUG
    private func readCaptureFixture() {
        clearDraft()
        reading = Task {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
            defer { try? FileManager.default.removeItem(at: url) }
            do {
                let fixture = """
                date,description,amount,currency,category
                2026-12-17,Salary,12400,ZAR,
                2026-12-18,Incorrect amount,not-a-number,ZAR,
                2026-12-19,Groceries,-285.50,ZAR,Groceries
                """
                try Data(fixture.utf8).write(to: url)
                let result = try await CSVPreviewSource.read(url)
                try Task.checkCancellation()
                fixtureContainer = try Self.makeFixtureContainer()
                records = result.records
                sourceIdentity = result.identity
                columnCount = result.records.map { $0.fields.count }.max() ?? 0
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled else { return }
                self.error = CSVPreviewSource.message(for: error)
            }
            reading = nil
        }
    }

    private static func makeFixtureContainer() throws -> ModelContainer {
        let schema = Schema(versionedSchema: AccountCurrentSchema.self)
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, migrationPlan: AccountMigrationPlan.self, configurations: [configuration])
        let context = ModelContext(container)
        context.autosaveEnabled = false
        context.insert(FinancialAccountRecord(id: fixtureAccountID, name: "Everyday",
            kindRawValue: FinancialAccountKind.bank.rawValue, currencyCode: "ZAR"))
        context.insert(FinancialCategoryRecord(id: fixtureCategoryID, name: "Groceries",
            kindRawValue: FinancialCategoryKind.expense.rawValue, sortOrder: 1))
        context.insert(TransactionRecord(id: fixtureDuplicateID, kindRawValue: TransactionKind.income.rawValue,
            amountCanonical: "12400", currencyCode: "ZAR", dateISO: "2026-12-17", periodStartISO: "2026-12-01",
            periodEndISO: "2026-12-31", accountID: fixtureAccountID, descriptionText: "Salary"))
        try context.save()
        return container
    }

    /// The real-store capture lane needs one spending category in the store it imports into. It creates
    /// one only when there is none, and it never touches a transaction.
    private static func ensureCaptureCategory(in context: ModelContext) throws {
        let existing = try FinancialCategoryManagement.selectable(in: context, for: .expenseTransaction)
        guard existing.isEmpty else { return }
        context.insert(FinancialCategoryRecord(name: "Groceries",
            kindRawValue: FinancialCategoryKind.expense.rawValue, sortOrder: 1))
        try context.save()
    }
    #endif

    private func buildPreview() {
        guard let account = selectedAccount else { return }
        clearPreview()
        var fixedMapping = mapping
        fixedMapping.defaultCurrencyCode = useAccountCurrency ? account.currencyCode : nil
        let rawRecords = records
        let decodeExport = useVersionedExport
        let rowEdits = overrides
        let included = includedDuplicates
        let excluded = excludedRows
        do {
            try fixedMapping.validate(columnCount: columnCount)
            let accountID: UUID? = account.id
            let accountCurrency = account.currencyCode
            let confirmedMapping = fixedMapping
            let transactionQuery = FetchDescriptor<TransactionRecord>(predicate: #Predicate { $0.accountID == accountID })
            let reader: ModelContext
            #if DEBUG
            if let fixtureContainer { reader = ModelContext(fixtureContainer) }
            else { reader = context }
            #else
            reader = context
            #endif
            let recordedMovements = try reader.fetch(transactionQuery)
            let recorded = recordedMovements.compactMap { CSVPreviewDuplicateKey.indexedRecord($0) }
            // FIN-17: which batches this account was imported from, so a movement can name the file and the
            // row it came from. A hash is derived data: the file itself was read once and released.
            let batchAccountID = account.id
            let batches = try reader.fetch(FetchDescriptor<ImportBatchRecord>(
                predicate: #Predicate { $0.accountID == batchAccountID }
            ))
            let batchHashes = Dictionary(batches.map { ($0.id, $0.fileSHA256) },
                                         uniquingKeysWith: { first, _ in first })
            let recordedSources = Dictionary(grouping: recordedMovements.compactMap {
                CSVPreviewSourceKey.indexedRecord($0, batchHashes: batchHashes)
            }, by: \.key)
            let fileSHA256 = sourceIdentity?.sha256
            let categoryRows = try FinancialCategoryManagement.active(in: reader).compactMap { record -> (String, UUID)? in
                guard let kind = record.kind,
                      FinancialCategoryRules.permittedUses(for: kind).contains(.expenseTransaction) else { return nil }
                return (record.name, record.id)
            }
            let categories = Dictionary(grouping: categoryRows, by: { $0.0 })
            let existing = Dictionary(grouping: recorded, by: \.key)
            reviewing = Task {
                let worker = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    let input = try decodeExport ? CSVTransactionExport.prepareForReimport(rawRecords).records : rawRecords
                    return try CSVImportPreviewBuilder.build(
                        records: input,
                        mapping: confirmedMapping,
                        expectedCurrencyCode: accountCurrency,
                        overrides: rowEdits,
                        excludedRecordNumbers: excluded,
                        includedDuplicateRecordNumbers: included,
                        resolveCategoryID: { name in
                            guard let matches = categories[name], matches.count == 1 else { return nil }
                            return matches[0].1
                        },
                        existingDuplicateIDs: { row in
                            existing[CSVPreviewDuplicateKey(row)]?.map(\.id) ?? []
                        },
                        existingSourceIdentityIDs: { recordNumber in
                            guard let fileSHA256 else { return [] }
                            let key = CSVPreviewSourceKey(fileSHA256: fileSHA256,
                                                          sourceRecordNumber: recordNumber)
                            return recordedSources[key]?.map(\.id) ?? []
                        }
                    )
                }
                do {
                    let result = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: { worker.cancel() }
                    try Task.checkCancellation()
                    preview = result
                } catch is CancellationError { return }
                catch {
                    guard !Task.isCancelled else { return }
                    self.error = CSVPreviewSource.message(for: error)
                }
                reviewing = nil
            }
        } catch {
            self.error = CSVPreviewSource.message(for: error)
        }
    }
}

private struct CSVOpenPicker: UIViewControllerRepresentable {
    let onResult: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onResult: onResult) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.commaSeparatedText], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onResult: (URL?) -> Void
        init(onResult: @escaping (URL?) -> Void) { self.onResult = onResult }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onResult(urls.first)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onResult(nil) }
    }
}

/// Reads the original in place under a temporary security scope, never creating a copy,
/// retaining the URL/bookmark or writing any content to disk. Parser ceilings are defensive,
/// not published or measured supported limits.
/// FIN-17: which file a preview came from, as derived data: its SHA-256 and its size. The file itself is
/// read, hashed and released; nothing here keeps a copy of it.
struct CSVImportSourceIdentity: Sendable, Equatable {
    let sha256: String
    let byteCount: Int
}

/// What a read hands back: the records, and the identity of the bytes they came from.
struct CSVPreviewRead: Sendable {
    let records: [CSVParsedRecord]
    let identity: CSVImportSourceIdentity
}

enum CSVPreviewSource {
    // NSFileCoordinator owns its escaping accessor. Capture this copyable reference instead of
    // trying to move a noncopyable Mutex into the closure and then read it again afterwards.
    private final class CoordinatedReadResult: Sendable {
        private let value = Mutex<Result<CSVPreviewRead, Error>?>(nil)

        func store(_ result: Result<CSVPreviewRead, Error>) { value.withLock { $0 = result } }
        func read() -> Result<CSVPreviewRead, Error>? { value.withLock { $0 } }
    }

    static func read(_ url: URL, limits: CSVParserLimits = .standard) async throws -> CSVPreviewRead {
        let worker = Task.detached(priority: .userInitiated) {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            var coordinationError: NSError?
            let result = CoordinatedReadResult()
            NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { coordinated in
                let parsed = Result { try readCoordinatedFile(coordinated, limits: limits) }
                result.store(parsed)
            }
            if let coordinationError { throw coordinationError }
            guard let parsed = result.read() else { throw CocoaError(.fileReadUnknown) }
            return try parsed.get()
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: { worker.cancel() }
    }

    private static func readCoordinatedFile(_ url: URL, limits: CSVParserLimits) throws -> CSVPreviewRead {
        try Task.checkCancellation()
        guard limits.maximumFileBytes >= 0 else { throw CSVParserError.invalidLimits }
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard attributes.isRegularFile == true else { throw CocoaError(.fileReadUnsupportedScheme) }
        if let size = attributes.fileSize, size > limits.maximumFileBytes {
            throw CSVParserError.fileTooLarge(maximumBytes: limits.maximumFileBytes)
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        while true {
            try Task.checkCancellation()
            let remaining = limits.maximumFileBytes - data.count
            let count = min(remaining, 32_768)
            guard let chunk = try file.read(upToCount: count + 1), !chunk.isEmpty else { break }
            guard chunk.count <= remaining else { throw CSVParserError.fileTooLarge(maximumBytes: limits.maximumFileBytes) }
            data.append(chunk)
        }
        try Task.checkCancellation()
        let records = try CSVRecordParser.parse(data, limits: limits)
        let identity = CSVImportSourceIdentity(sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
                                               byteCount: data.count)
        return CSVPreviewRead(records: records, identity: identity)
    }

    static func message(for error: Error) -> String {
        if let error = error as? CSVParserError {
            switch error {
            case .fileTooLarge, .tooManyRecords, .tooManyColumns, .fieldTooLarge:
                return "This file is too large or complex for the import. Choose a smaller CSV."
            case .invalidUTF8: return "This is not UTF-8 text. Export it as a UTF-8 CSV and try again."
            case .unexpectedQuote(let row, let column), .unexpectedCharacterAfterQuote(let row, let column),
                 .unterminatedQuotedField(let row, let column), .bareCarriageReturn(let row, let column):
                return "The CSV could not be read at record \(row), column \(column). Fix the file and choose it again."
            case .invalidLimits: break
            }
        }
        if let error = error as? CSVColumnMappingError {
            switch error {
            case .missingRequiredField(let field): return "Choose a column for \(field.label)."
            case .duplicateColumn(let index, _): return "Column \(index + 1) is mapped twice. Use it for only one field."
            case .negativeColumn, .columnOutOfRange: return "A mapped column is not in the CSV. Review the mapping."
            case .fieldNotUsedByAmountConvention: return "One of the mapped columns does not match the amount format."
            }
        }
        // Never surface system descriptions: they can include a filename or path.
        return "The CSV could not be opened. Check that the file is available, then try again."
    }
}

/// Conservative flags, never a merge decision: compare like-for-like values within one account.
struct CSVPreviewDuplicateKey: Hashable, Sendable {
    struct Indexed: Sendable {
        let key: CSVPreviewDuplicateKey
        let id: UUID
    }

    private let kind: String
    private let dateISO: String
    private let amount: DecimalAmount

    init(_ row: CSVImportCandidate) {
        self.init(kind: row.kind.rawValue, dateISO: row.date.iso8601, amount: row.amount)
    }

    private init(kind: String, dateISO: String, amount: DecimalAmount) {
        self.kind = kind
        self.dateISO = dateISO
        self.amount = amount
    }

    @MainActor
    static func indexedRecord(_ record: TransactionRecord) -> Indexed? {
        guard let amount = record.amount else { return nil }
        return Indexed(
            key: CSVPreviewDuplicateKey(kind: record.kindRawValue, dateISO: record.dateISO, amount: amount),
            id: record.id
        )
    }
}

/// FIN-17: where a movement came from inside one file, so the same statement row is recognised when the
/// same file is chosen a second time. Keyed on the file's hash and the row's logical record number, never
/// on the values the row happened to hold: two identical rows in one statement are two movements, and the
/// same row read twice is one.
struct CSVPreviewSourceKey: Hashable, Sendable {
    struct Indexed: Sendable {
        let key: CSVPreviewSourceKey
        let id: UUID
    }

    private let fileSHA256: String
    private let sourceRecordNumber: Int

    init(fileSHA256: String, sourceRecordNumber: Int) {
        self.fileSHA256 = fileSHA256
        self.sourceRecordNumber = sourceRecordNumber
    }

    /// The movement's origin, when it was imported from a file whose batch the store still holds. A
    /// movement written by hand, or one whose batch is gone, has no source identity and is never matched
    /// here: an absent batch must not be read as a new statement.
    @MainActor
    static func indexedRecord(_ record: TransactionRecord, batchHashes: [UUID: String]) -> Indexed? {
        guard let batchID = record.importBatchID,
              let fileSHA256 = batchHashes[batchID],
              let sourceRecordNumber = record.sourceRecordNumber else { return nil }
        return Indexed(key: CSVPreviewSourceKey(fileSHA256: fileSHA256, sourceRecordNumber: sourceRecordNumber),
                       id: record.id)
    }
}

private extension CSVImportPreviewRow {
    /// What the row is, before which record it is: the description a person recognises, with the
    /// source record number kept as secondary information rather than the headline. A row still in
    /// review has no candidate, so the description is read from the cell the mapping points at; the
    /// number is the headline only when the file gave no description at all.
    func headline(mapping: CSVColumnMapping) -> String {
        if let description = candidate?.descriptionText, !description.isEmpty { return description }
        if let description = cell(.description, mapping: mapping) { return description }
        return "Record \(sourceRecordNumber)"
    }

    /// The date, amount and kind on one line, so a row can be recognised without opening it. While a
    /// row is in review the line reports the date and amount as the file wrote them, because the
    /// parsed ones do not exist yet.
    func subtitle(mapping: CSVColumnMapping) -> String {
        if let candidate {
            return "\(candidate.date.iso8601) · \(candidate.amount.currencyCode) \(candidate.amount.canonicalValue) · \(candidate.kind.rawValue.capitalized)"
        }
        let amountText = cell(.amount, mapping: mapping)
            ?? cell(.debit, mapping: mapping)
            ?? cell(.credit, mapping: mapping)
        let asWritten = [cell(.date, mapping: mapping), amountText].compactMap { $0 }
        return asWritten.isEmpty ? status.label : asWritten.joined(separator: " · ")
    }

    /// The text of the cell the mapping points at for a field, when the file supplied one.
    func cell(_ field: CSVImportField, mapping: CSVColumnMapping) -> String? {
        guard let column = mapping.column(for: field), rawFields.indices.contains(column) else { return nil }
        let text = rawFields[column].trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

}

private extension CSVImportField {
    var label: String { rawValue.capitalized }
}

private extension CSVDateFormat {
    var example: String {
        switch self {
        case .isoYearMonthDay: "2026-12-17 (year-month-day)"
        case .yearMonthDayCompact: "20261217 (year month day)"
        case .dayMonthYearSlash: "17/12/2026 (day/month/year)"
        case .monthDayYearSlash: "12/17/2026 (month/day/year)"
        case .dayMonthYearDash: "17-12-2026 (day-month-year)"
        case .monthDayYearDash: "12-17-2026 (month-day-year)"
        case .dayMonthNameYear: "01Mar2026 (day month name year)"
        }
    }
}

private extension CSVImportRowStatus {
    var label: String {
        switch self {
        case .valid: "Ready to review"
        case .possibleDuplicate: "Possible duplicate"
        case .needsReview: "Needs review"
        case .invalid: "Invalid"
        case .excluded: "Excluded"
        }
    }
}

private extension CSVImportIssue {
    var explanation: String {
        switch self {
        case .missingValue(let field): "Missing \(field.label)."
        case .unparseableDate: "The date does not match the selected format."
        case .unparseableAmount: "The amount does not match the selected format."
        case .amountNotPositive: "The amount needs to be greater than zero."
        case .amountColumnsConflict: "The row supplies both a debit and a credit."
        case .amountSignConflictsWithKind: "The amount direction disagrees with the row's type."
        case .descriptionRequired: "A description is required."
        case .missingCurrency: "No currency is mapped or confirmed for this row."
        case .currencyDoesNotMatchAccount(let expected): "The row’s currency differs from the selected account (\(expected))."
        case .unparseableCurrency: "The row does not contain a supported currency code."
        case .kindRequired: "The row does not say what type of movement it is."
        case .unsupportedKind: "The movement type is not recognised."
        case .transferRowNotSupported: "A single CSV row cannot represent both sides of a transfer."
        case .refundNeedsLinkedExpense: "A refund has to be linked to the expense it offsets. This CSV format cannot provide that link."
        case .missingCategory: "An expense or refund needs a category."
        case .unresolvedCategory: "The label does not match a single active spending category."
        case .categoryNotAllowed: "This movement type does not take a category."
        }
    }
}
