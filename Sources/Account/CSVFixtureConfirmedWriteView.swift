#if DEBUG
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Invoked only with the synthetic, privately constructed in-memory store. The real app store is
/// never passed to this screen, even when a debug build runs on someone’s actual iPhone.
struct CSVFixtureConfirmedWriteView: View {
    @Environment(\.dismiss) private var dismiss
    let plan: CSVPreviewWriteSet
    let accountingDay: Int
    let container: ModelContainer
    let clearSource: () -> Void

    @State private var reason = ""
    @State private var confirmed = false
    @State private var working = false
    @State private var outcomeUncertain = false
    @State private var receipt: CSVImportReceipt?
    @State private var error: String?
    @State private var showingExporter = false
    @State private var exportDocument: CSVFixtureExportDocument?

    private var requiresAmendmentReason: Bool {
        plan.rows.contains { $0.completedPeriod != nil }
    }

    var body: some View {
        Group {
            if let receipt {
                List {
                    Section("Sample import completed") {
                        LabeledContent("Transactions recorded", value: "\(receipt.rows.count)")
                        LabeledContent("Source rows excluded", value: "\(receipt.excludedRecordNumbers.count)")
                        Text("Only the temporary sample account changed. Your account was not touched.")
                            .foregroundStyle(.secondary)
                    }
                    Section {
                        Button("Export sample transactions", action: exportSample)
                            .accessibilityIdentifier("csv.fixture.export")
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
                            Text("Sample mode · no changes to your account").font(.footnote)
                            if requiresAmendmentReason {
                                TextField("Reason for changing a completed period", text: $reason)
                                    .textFieldStyle(.roundedBorder)
                            }
                            Button("Import \(plan.rows.count) sample transactions") { confirmed = true }
                                .buttonStyle(.borderedProminent)
                                .disabled(working || outcomeUncertain || (requiresAmendmentReason && reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                                .accessibilityIdentifier("csv.fixture.confirm-start")
                            if working { ProgressView("Checking the imported records") }
                        }
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.thinMaterial)
                    }
            }
        }
        .confirmationDialog("Import these sample transactions?", isPresented: $confirmed, titleVisibility: .visible) {
            Button("Import \(plan.rows.count) sample transactions", action: importSample)
                .accessibilityIdentifier("csv.fixture.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will add exactly the rows in the reviewed write set to the temporary sample account.")
        }
        .fileExporter(isPresented: $showingExporter, document: exportDocument,
                      contentType: .commaSeparatedText, defaultFilename: "account-sample-transactions.csv") { result in
            if case .failure = result { error = "The sample transactions were recorded, but the CSV could not be saved. You can export it again." }
            exportDocument = nil
        }
        .alert("Sample CSV", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
        .interactiveDismissDisabled(working)
    }

    private func importSample() {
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
                self.error = "The sample save could not be verified. This write set will not be offered for a retry."
            } catch CSVAtomicImportError.staleReview(let number) {
                self.error = "Record \(number) no longer matches the review. Return to the preview before trying again."
            } catch CSVAtomicImportError.reasonRequired {
                self.error = "Add your reason for writing to a completed period. Nothing was written."
            } catch {
                self.error = "The sample import did not complete. Return to the preview and check the write set."
            }
        }
    }

    private func exportSample() {
        guard let receipt else { return }
        do {
            exportDocument = CSVFixtureExportDocument(data: try CSVTransactionExport.encode(receipt.rows))
            showingExporter = true
        } catch {
            self.error = "The sample transactions were recorded, but the export could not be prepared."
        }
    }
}

private struct CSVFixtureExportDocument: FileDocument {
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
#endif
