import SwiftData
import SwiftUI

/// FIN-07 (issue #82): the register. Every movement here was typed in by the user, with no bank
/// connection anywhere in the path, and each one belongs to the accounting period its own date falls
/// in. Income and expense are kept apart, a refund reduces the expense it names, and a transfer is
/// counted but never enters either total.
///
/// Split out of one 470-line file (#394): the screen and its state stay here, the sections and the
/// row view are in `TransactionsSubScreens.swift`, and the reads and formatting are in
/// `TransactionsReads.swift`. Nothing but the split changed. The members the other two files reach
/// are no longer `private` because a Swift `private` member is visible only inside its own file, so
/// a member used from another of the three has to be internal.
struct TransactionsView: View {
    @Environment(\.modelContext) var modelContext
    @AppStorage("accountingDay") var accountingDay = 1
    @AppStorage("primaryCurrencyCode") var primaryCurrencyCode = ""

    @Query(sort: [SortDescriptor(\TransactionRecord.dateISO, order: .reverse)])
    var allTransactions: [TransactionRecord]

    @Query(sort: [SortDescriptor(\TransactionAmendmentRecord.occurredAt, order: .reverse)])
    var allAmendments: [TransactionAmendmentRecord]

    @State var kindFilter: TransactionKind?
    @State var categoryFilter: UUID?
    @State var accountFilter: UUID?
    @State var searchText = ""
    @State var showingForm = false
    @State private var showingTransfer = false
    @State private var showingCSVPreview = false
    @State var editing: TransactionRecord?
    @State var errorMessage: String?
    /// Which period the register is showing. The register reads history, so it is anchored to a date
    /// the user can step, not to today.
    @State var anchorDate = Date()
    @State var correcting: TransactionRecord?
    @State private var addingToAClosedPeriod = false

    var body: some View {
        List {
            navigationSection
            if let failure = readFailure {
                CouldNotLoadSection(subject: "These movements", reason: failure)
            }
            totalsSection
            filterSection
            movementsSection
            amendmentsSection
        }
        .navigationTitle("Transactions")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Search descriptions and notes")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showingCSVPreview = true } label: {
                        Label("Import from a CSV", systemImage: "doc.text")
                    }
                    if periodIsCompleted {
                        Button {
                            addingToAClosedPeriod = true
                        } label: {
                            Label("Record a movement in this period", systemImage: "plus")
                        }
                    } else {
                        Button {
                            editing = nil
                            showingForm = true
                        } label: {
                            Label("Record a movement", systemImage: "plus")
                        }
                        Button {
                            showingTransfer = true
                        } label: {
                            Label("Record a transfer", systemImage: "arrow.left.arrow.right")
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add")
            }
        }
        .sheet(isPresented: $showingCSVPreview) {
            NavigationStack { CSVPreviewFlow() }
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: $showingForm) {
            TransactionForm(
                existing: editing,
                accountingDay: accountingDay,
                defaultCurrencyCode: preferredCurrency
            ) { message in
                errorMessage = message
            }
        }
        .sheet(isPresented: $showingTransfer) {
            TransferForm(accountingDay: accountingDay) { message in
                errorMessage = message
            }
        }
        .sheet(item: $correcting) { record in
            TransactionAmendmentSheet(
                existing: record,
                accountingDay: accountingDay,
                defaultCurrencyCode: preferredCurrency
            ) { message in
                errorMessage = message
            }
        }
        .sheet(isPresented: $addingToAClosedPeriod) {
            TransactionAmendmentSheet(
                existing: nil,
                accountingDay: accountingDay,
                defaultCurrencyCode: preferredCurrency
            ) { message in
                errorMessage = message
            }
        }
        .alert("Transactions", isPresented: showingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: Sections

    private var navigationSection: some View {
        Section {
            HStack {
                Button {
                    step(backwards: true)
                } label: {
                    Label("Previous period", systemImage: "chevron.left")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Previous period")
                Spacer()
                Button("Today") { anchorDate = Date() }
                    .buttonStyle(.borderless)
                    .disabled(isShowingTheCurrentPeriod)
                Spacer()
                Button {
                    step(backwards: false)
                } label: {
                    Label("Next period", systemImage: "chevron.right")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .disabled(isShowingTheCurrentPeriod)
                .accessibilityLabel("Next period")
            }
            if periodIsCompleted {
                Text("This period is completed, so its movements are history. Correct one with a reason, and the correction is audited.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var totalsSection: some View {
        if let period = currentPeriod, let actuals = actualsState.value {
            Section {
                LabeledContent("Period", value: "\(period.startDate.iso8601) to \(period.endDate.iso8601)")
                if actuals.income.isEmpty {
                    LabeledContent("Income recorded", value: "None")
                } else {
                    ForEach(actuals.income.keys.sorted(), id: \.self) { code in
                        LabeledContent("Income recorded (\(code))", value: money(actuals.income[code] ?? 0, code))
                    }
                }
                if actuals.expenses.isEmpty {
                    LabeledContent("Expenses recorded", value: "None")
                } else {
                    ForEach(actuals.expenses.keys.sorted(), id: \.self) { code in
                        LabeledContent("Expenses recorded (\(code))", value: money(actuals.expenses[code] ?? 0, code))
                    }
                }
                if actuals.transferCount > 0 {
                    LabeledContent("Transfers", value: "\(actuals.transferCount), excluded from both totals")
                }
            } header: {
                Text("This period")
            } footer: {
                Text("These are movements you recorded, not what you expected. A refund reduces the expense it belongs to and is never income, and a transfer counts as neither.")
            }
        }
    }
}
