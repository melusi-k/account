import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The confirm step for a reviewed write set, and the receipt that follows it.
///
/// It writes the plan through `CSVAtomicImportWriter` into the container it is given: the app's own
/// store for a real import into the account chosen in the mapping, or the synthetic in-memory store the
/// capture lane uses. Nothing here decides what is written. The writer refuses a plan that carries an
/// unresolved row, an unkept duplicate, or an account that is no longer there, so this screen is a
/// confirmation and not the safety check.
struct CSVImportConfirmView: View {
    @Environment(\.dismiss) private var dismiss
    let plan: CSVPreviewWriteSet
    let accountingDay: Int
    let container: ModelContainer
    /// True for the synthetic sample store the capture lane uses, false for the app's own store.
    let sample: Bool
    let clearSource: () -> Void

    @State private var reason = ""
    @State private var confirmed = false
    @State private var working = false
    @State private var outcomeUncertain = false
    @State private var receipt: CSVImportReceipt?
    @State private var error: String?
    @State private var showingExporter = false
    @State private var exportDocument: CSVImportExportDocument?

    private var requiresAmendmentReason: Bool {
        plan.rows.contains { $0.completedPeriod != nil }
    }

    private var importVerb: String {
        sample ? "Import \(plan.rows.count) sample transactions" : "Add \(plan.rows.count) entries to \(plan.accountName)"
    }

    var body: some View {
        Group {
            if let receipt {
                List {
                    Section(sample ? "Sample import completed" : "Import complete") {
                        LabeledContent("Account", value: receipt.accountName)
                        LabeledContent("Entries added", value: "\(receipt.rows.count)")
                        LabeledContent("Source rows excluded", value: "\(receipt.excludedRecordNumbers.count)")
                        LabeledContent("Import", value: String(receipt.id.uuidString.prefix(8)))
                        Text(sample
                             ? "Only the temporary sample account changed. Your account was not touched."
                             : "These entries were added to \(receipt.accountName). Nothing that was already recorded was changed or removed.")
                            .foregroundStyle(.secondary)
                    }
                    Section {
                        Button("Export these \(receipt.rows.count) entries", action: exportEntries)
                            .accessibilityIdentifier("csv.import.export")
                    }
                }
                .navigationTitle("Import receipt")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            } else {
                CSVPreviewWriteSetView(plan: plan)
                    .safeAreaInset(edge: .bottom) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(sample ? "Sample mode · no changes to your account" : "This adds entries to \(plan.accountName).")
                                .font(.footnote)
                            if requiresAmendmentReason {
                                TextField("Reason for changing a completed period", text: $reason)
                                    .textFieldStyle(.roundedBorder)
                            }
                            Button(importVerb) { confirmed = true }
                                .buttonStyle(.borderedProminent)
                                .disabled(working || outcomeUncertain || (requiresAmendmentReason && reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                                .accessibilityIdentifier("csv.import.confirm-start")
                            if working { ProgressView("Checking the imported records") }
                        }
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.thinMaterial)
                    }
            }
        }
        .confirmationDialog(sample ? "Import these sample transactions?" : "Add these entries?", isPresented: $confirmed, titleVisibility: .visible) {
            Button(importVerb, action: performImport)
                .accessibilityIdentifier("csv.import.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will add exactly the rows in the reviewed write set. Nothing already recorded is changed.")
        }
        .fileExporter(isPresented: $showingExporter, document: exportDocument,
                      contentType: .commaSeparatedText,
                      defaultFilename: sample ? "account-sample-transactions.csv" : "account-import.csv") { result in
            if case .failure = result { error = "The entries were recorded, but the CSV could not be saved. You can export them again." }
            exportDocument = nil
        }
        .alert("CSV import", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
        .interactiveDismissDisabled(working)
    }

    private func performImport() {
        guard !working, !outcomeUncertain, receipt == nil else { return }
        working = true
        let reviewedID = plan.id
        let chosenReason = requiresAmendmentReason ? reason : nil
        Task { @MainActor in
            await Task.yield()
            defer { working = false }
            do {
                receipt = try CSVAtomicImportWriter.write(plan, confirmedPlanID: reviewedID, accountingDay: accountingDay,
                                                          amendmentReason: chosenReason, container: container)
                clearSource()
            } catch CSVAtomicImportError.verificationPending {
                outcomeUncertain = true
                clearSource()
                self.error = "The save could not be verified. This write set will not be offered for a retry."
            } catch CSVAtomicImportError.staleReview(let number) {
                self.error = "Record \(number) no longer matches the review. Return to the preview before trying again."
            } catch CSVAtomicImportError.unresolvedRows(let numbers) {
                self.error = "Record\(numbers.count == 1 ? "" : "s") \(numbers.map(String.init).joined(separator: ", ")) still need resolving. Nothing was written."
            } catch CSVAtomicImportError.duplicateNotResolved(let number) {
                self.error = "Record \(number) repeats a movement this account already has. Keep it explicitly or exclude it before importing. Nothing was written."
            } catch CSVAtomicImportError.accountMissing {
                self.error = "The account this import was prepared for is no longer here. Choose an account again before importing. Nothing was written."
            } catch CSVAtomicImportError.reasonRequired {
                self.error = "Add your reason for writing to a completed period. Nothing was written."
            } catch {
                self.error = "The import did not complete. Return to the preview and check the write set."
            }
        }
    }

    private func exportEntries() {
        guard let receipt else { return }
        do {
            exportDocument = CSVImportExportDocument(data: try CSVTransactionExport.encode(receipt.rows))
            showingExporter = true
        } catch {
            self.error = "The entries were recorded, but the export could not be prepared."
        }
    }
}

private struct CSVImportExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
