import SwiftData
import SwiftUI

/// Commitment detail: current values plus edit, end and delete actions.
/// Delete is an explicit warning and confirmation (AC-010); end closes any open
/// pause at the effective end date (AC-015). Completed accounts never change.
struct CommitmentDetailView: View {
    let commitmentID: UUID

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @AppStorage("accountingDay") private var accountingDay = 1
    @Query private var matches: [CommitmentRecord]
    @Query private var categories: [CategoryRecord]
    @Query private var pauseRecords: [CommitmentPauseIntervalRecord]

    @State private var showingEdit = false
    @State private var showingEndSheet = false
    @State private var endDate = Date()
    @State private var showingDeleteConfirmation = false
    @State private var actionErrorMessage: String? = nil
    @State private var occurrenceStates: [CommitmentOccurrenceState] = []

    init(commitmentID: UUID) {
        self.commitmentID = commitmentID
        _matches = Query(filter: #Predicate<CommitmentRecord> { $0.id == commitmentID })
        _pauseRecords = Query(filter: #Predicate<CommitmentPauseIntervalRecord> { $0.commitmentID == commitmentID })
    }

    private var record: CommitmentRecord? {
        matches.first
    }

    private var categoryName: String {
        guard let record,
              let category = categories.first(where: { $0.id == record.categoryID }) else {
            return "Deleted category"
        }
        return category.name
    }

    var body: some View {
        Group {
            if let record {
                detailList(record)
            } else {
                ContentUnavailableView(
                    "Commitment not found",
                    systemImage: "questionmark.circle",
                    description: Text("It may have been deleted.")
                )
            }
        }
        .navigationTitle(record?.name ?? "Commitment")
        .sheet(isPresented: $showingEdit) {
            if let record {
                NavigationStack {
                    CommitmentFormView(mode: .edit(record))
                }
            }
        }
        .sheet(isPresented: $showingEndSheet) {
            endSheet
        }
        .alert("Delete this commitment?", isPresented: $showingDeleteConfirmation) {
            Button("Delete", role: .destructive) {
                delete()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes it from the active list and any unfinished monthly accounts. Completed monthly accounts keep their recorded details. This cannot be undone.")
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { actionErrorMessage != nil },
            set: { if !$0 { actionErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionErrorMessage ?? "")
        }
    }

    private func detailList(_ record: CommitmentRecord) -> some View {
        List {
            Section("Commitment") {
                row("Name", record.name)
                row("Category", categoryName)
                row("Type", record.kindRawValue == CommitmentKind.recurring.rawValue ? "Recurring" : "Once-off")
                if record.isEnded {
                    row("Status", "Ended\(endDateText(record).map { " on \($0)" } ?? "")")
                } else if isPaused {
                    row("Status", "Paused")
                }
            }
            Section("Schedule") {
                if record.kindRawValue == CommitmentKind.recurring.rawValue {
                    if let activation = civilDate(record.activationDateISO) {
                        row("Starts", format(activation))
                    }
                    if let firstDue = civilDate(record.dueDateISO) {
                        row("First due", format(firstDue))
                    }
                    if let frequency = record.recurrenceFrequencyRawValue.flatMap({ RecurrenceFrequency(rawValue: $0) }) {
                        row("Repeats", frequencyLabel(frequency))
                    }
                } else if let due = civilDate(record.dueDateISO) {
                    row("Due date", format(due))
                }
            }
            upcomingSection(record)
            if record.amountCanonical != nil || record.note != nil {
                Section("Details") {
                    if let amount = record.amountCanonical, let currency = record.currencyCode {
                        row("Amount", "\(currency) \(amount)")
                    }
                    if let note = record.note {
                        row("Note", note)
                    }
                }
            }
            Section {
                Button("Edit") {
                    showingEdit = true
                }
                if record.kindRawValue == CommitmentKind.recurring.rawValue && !record.isEnded {
                    // AC-052: the same pause/resume the widget quick action performs.
                    // Reversible, no confirmation required, completed accounts never change.
                    Button(isPaused ? "Resume commitment" : "Pause commitment") {
                        togglePause()
                    }
                }
                if !record.isEnded {
                    Button("End commitment") {
                        endDate = Date()
                        showingEndSheet = true
                    }
                }
                Button("Delete commitment", role: .destructive) {
                    showingDeleteConfirmation = true
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // iOS 26's floating tab bar overlaps the bottom of the list; keep the
            // action rows clear of it.
            Color.clear.frame(height: 64)
        }
        .task {
            refreshOccurrenceStates()
        }
    }

    /// #158: the detail lists the same occurrences the row acts on, with what the register has
    /// settled against each one.
    private func refreshOccurrenceStates() {
        guard let record else {
            occurrenceStates = []
            return
        }
        occurrenceStates = (try? CommitmentCapture.states(
            for: record,
            accountingDay: accountingDay,
            today: CivilDate.today(),
            count: 6,
            in: modelContext
        )) ?? []
    }

    private func captureOffer(for state: CommitmentOccurrenceState) -> CommitmentCaptureOffer? {
        guard let record else { return nil }
        return CommitmentCapture.offer(for: record, state: state, today: CivilDate.today())
    }

    @ViewBuilder
    private func upcomingSection(_ record: CommitmentRecord) -> some View {
        let states = record.isEnded ? [] : occurrenceStates
        if !states.isEmpty {
            Section {
                ForEach(states) { state in
                    if let offer = captureOffer(for: state) {
                        CommitmentOccurrenceCaptureRow(
                            offer: offer,
                            state: state,
                            onRestore: { date in
                                restore(date)
                                refreshOccurrenceStates()
                            },
                            onRecorded: refreshOccurrenceStates
                        )
                    }
                }
            } header: {
                Text("Next occurrences")
            } footer: {
                Text("Answering an occurrence records it against the register: paid records the occurrence's amount, part paid records what you enter and leaves the rest outstanding, and skipped removes only that day from the schedule. Nothing else changes, and a skipped occurrence can be restored.")
            }
        }
    }

    /// An open pause that covers today pauses the commitment now (AC-052).
    private var isPaused: Bool {
        let today = CivilDate.today()
        return pauseRecords.contains { stored in
            stored.endDateISO == nil
                && ((try? CivilDate(iso8601: stored.startDateISO)).map { $0 <= today } ?? false)
        }
    }

    private func togglePause() {
        do {
            if isPaused {
                try CommitmentManagement.resumeCommitment(id: commitmentID, on: CivilDate.today(), in: modelContext)
            } else {
                try CommitmentManagement.pauseCommitment(id: commitmentID, from: CivilDate.today(), in: modelContext)
            }
            // The eligibility reconciliation can add or drop the entry, so the
            // extensions get a fresh snapshot.
            SharedSnapshotPublisher.publish(in: modelContext, accountingDay: accountingDay)
        } catch {
            actionErrorMessage = "The commitment could not be updated. Nothing changed; try again. (\(error.localizedDescription))"
        }
    }

    private func restore(_ date: CivilDate) {
        do {
            try CommitmentManagement.restoreOccurrence(
                commitmentID: commitmentID,
                on: date,
                in: modelContext
            )
        } catch {
            actionErrorMessage = "That occurrence could not be restored. Nothing changed; try again. (\(error.localizedDescription))"
        }
    }

    private var endSheet: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Effective end date", selection: $endDate, displayedComponents: .date)
                } footer: {
                    Text("The commitment stays in the current accounting period if it was due while active. It is excluded from future periods. Completed accounts are not affected.")
                }
            }
            .navigationTitle("End commitment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        showingEndSheet = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("End commitment") {
                        end()
                    }
                }
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        LabeledContent(label, value: value)
    }

    private func civilDate(_ iso: String?) -> CivilDate? {
        iso.flatMap { try? CivilDate(iso8601: $0) }
    }

    private func endDateText(_ record: CommitmentRecord) -> String? {
        civilDate(record.effectiveEndDateISO).map(format)
    }

    private func format(_ date: CivilDate) -> String {
        date.dateForPicker().formatted(date: .abbreviated, time: .omitted)
    }

    private func frequencyLabel(_ frequency: RecurrenceFrequency) -> String {
        switch frequency {
        case .weekly: return "Weekly"
        case .fortnightly: return "Fortnightly"
        case .monthly: return "Monthly"
        case .yearly: return "Yearly"
        }
    }

    private func end() {
        let civil = CivilDate(localDate: endDate)
        do {
            try CommitmentManagement.endCommitment(
                id: commitmentID,
                effectiveEndDate: civil,
                in: modelContext
            )
            showingEndSheet = false
        } catch {
            actionErrorMessage = "The commitment could not be ended. Nothing changed; try again. (\(error.localizedDescription))"
            showingEndSheet = false
        }
    }

    private func delete() {
        do {
            try AccountPersistenceOperations.deleteCommitment(id: commitmentID, in: modelContext)
            dismiss()
        } catch {
            actionErrorMessage = "The commitment could not be deleted. Nothing changed; try again. (\(error.localizedDescription))"
        }
    }
}
