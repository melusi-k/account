import SwiftData
import SwiftUI

/// Counters for the typing diagnostics on the diag/typing-loss branch only. They are drawn in the
/// form when the app is launched with -diagTypingTrace and read from the UI by
/// TypingLossDiagnosticsTests, so a normal launch counts nothing and draws nothing.
@MainActor
enum TypingDiagnostics {
    static let enabled = ProcessInfo.processInfo.arguments.contains("-diagTypingTrace")
    static var bodyEvaluations = 0
    static var amountFieldAppearances = 0
    static var amountChanges = 0
}

/// Counts one evaluation of the form's content every time SwiftUI rebuilds it. A view's init runs
/// when the builder runs, which is the thing being counted.
private struct TypingDiagnosticsBodyCounter: View {
    init() {
        if TypingDiagnostics.enabled { TypingDiagnostics.bodyEvaluations += 1 }
    }
    var body: some View { EmptyView() }
}

/// Add/edit commitment form. Validation is field-level and never clears entered
/// values (AC-005); a possible duplicate warns and lets the user continue or cancel
/// (AC-008); a once-off due date in a completed period is blocked with an
/// explanation (AC-006).
struct CommitmentFormView: View {
    enum Mode {
        case add
        case edit(CommitmentRecord)

        var title: String {
            switch self {
            case .add: return "Add commitment"
            case .edit: return "Edit commitment"
            }
        }
    }

    let mode: Mode
    /// Add mode only: starting values the user confirms, e.g. a carried-forward name.
    /// Used by BL-04's once-off carry-forward; the amount stays as given, never assumed.
    let prefill: CommitmentDraft?
    /// Add mode only: called with the created record after a successful save.
    let onSaved: ((CommitmentRecord) -> Void)?
    /// Add mode only: replaces the default createCommitment call so the caller can fold
    /// creation into a larger atomic operation (e.g. carry-forward, where the original's
    /// closure must commit in the same transaction). Receives the validated draft and the
    /// user's allow-duplicate confirmation; a throw keeps the form open with the error.
    let creationHandler: ((ValidatedCommitment, Bool) throws -> CommitmentRecord)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var categories: [CategoryRecord]
    @AppStorage("accountingDay") private var accountingDay = 1

    @State private var name = ""

    /// Which field in the form holds the keyboard, one case per field.
    ///
    /// Not a single Bool: a Bool shared by three fields makes all three claim the same focus, and
    /// SwiftUI resolves that to the first of them in the hierarchy, so tapping Amount or Note can
    /// put the keyboard back on Name and send what the person types into the wrong field.
    ///
    /// Cleared before the sheet is dismissed. A sheet that closes while a field still holds focus
    /// can leave the keyboard on screen over the screen behind it, which is what made the row that
    /// was just saved unreachable: ScreenCaptureUITests waits for the "Rent" row to be hittable
    /// after Save and it never became so.
    private enum FormField: Hashable {
        case name
        case amount
        case note
    }

    @FocusState private var focusedField: FormField?
    @State private var selectedCategoryID: UUID? = nil
    @State private var kind: CommitmentKind? = nil
    @State private var onceOffDueDate = Date()
    @State private var activationDate = Date()
    @State private var firstDueDate = Date()
    @State private var frequency: RecurrenceFrequency? = nil
    @State private var amountText = ""
    @State private var currencyCode: String? = nil
    @State private var note = ""

    @State private var initialDraft = CommitmentDraft()
    @State private var issues: [CommitmentDraftIssue] = []
    @State private var duplicateNames: [String] = []
    @State private var showingDuplicateAlert = false
    @State private var blockedPeriodMessage: String? = nil
    @State private var saveErrorMessage: String? = nil
    @State private var showingDiscardConfirmation = false

    @AccessibilityFocusState private var errorSummaryFocused: Bool

    init(
        mode: Mode,
        prefill: CommitmentDraft? = nil,
        onSaved: ((CommitmentRecord) -> Void)? = nil,
        creationHandler: ((ValidatedCommitment, Bool) throws -> CommitmentRecord)? = nil
    ) {
        self.mode = mode
        self.prefill = prefill
        self.onSaved = onSaved
        self.creationHandler = creationHandler
        if case .edit(let record) = mode {
            _name = State(initialValue: record.name)
            _selectedCategoryID = State(initialValue: record.categoryID)
            let recordKind = CommitmentKind(rawValue: record.kindRawValue)
            _kind = State(initialValue: recordKind)
            if let dueISO = record.dueDateISO, let due = try? CivilDate(iso8601: dueISO) {
                switch recordKind {
                case .onceOff:
                    _onceOffDueDate = State(initialValue: due.dateForPicker())
                case .recurring:
                    _firstDueDate = State(initialValue: due.dateForPicker())
                case nil:
                    break
                }
            }
            if let activationISO = record.activationDateISO,
               let activation = try? CivilDate(iso8601: activationISO) {
                _activationDate = State(initialValue: activation.dateForPicker())
            }
            if let frequencyRaw = record.recurrenceFrequencyRawValue {
                _frequency = State(initialValue: RecurrenceFrequency(rawValue: frequencyRaw))
            }
            if let amount = record.amountCanonical {
                _amountText = State(initialValue: amount)
            }
            _currencyCode = State(initialValue: record.currencyCode)
            _note = State(initialValue: record.note ?? "")
        } else {
            if let prefill {
                _name = State(initialValue: prefill.name)
                _selectedCategoryID = State(initialValue: prefill.categoryID)
                _kind = State(initialValue: prefill.kind)
                if let due = prefill.onceOffDueDate {
                    _onceOffDueDate = State(initialValue: due.dateForPicker())
                }
                if let firstDue = prefill.recurringFirstDueDate {
                    _firstDueDate = State(initialValue: firstDue.dateForPicker())
                }
                if let activation = prefill.recurringActivationDate {
                    _activationDate = State(initialValue: activation.dateForPicker())
                }
                _frequency = State(initialValue: prefill.recurringFrequency)
                _amountText = State(initialValue: prefill.amountText)
                _currencyCode = State(initialValue: prefill.currencyCode)
                _note = State(initialValue: prefill.note)
            }
            if prefill?.currencyCode == nil {
                // Decision 21: prefer the primary display currency (set on first launch
                // or in Settings), then the device region's currency.
                let storedPrimary = UserDefaults.standard.string(forKey: "primaryCurrencyCode")
                let deviceCurrency = Locale.current.currency?.identifier
                let preferred = [storedPrimary, deviceCurrency]
                    .compactMap { $0 }
                    .first { CurrencyPrecision.minorUnit(for: $0) != nil }
                if let preferred {
                    _currencyCode = State(initialValue: preferred)
                }
            }
        }
    }

    private var currentDraft: CommitmentDraft {
        CommitmentDraft(
            name: name,
            categoryID: selectedCategoryID,
            kind: kind,
            onceOffDueDate: kind == .onceOff ? CivilDate(localDate: onceOffDueDate) : nil,
            recurringFirstDueDate: kind == .recurring ? CivilDate(localDate: firstDueDate) : nil,
            recurringActivationDate: kind == .recurring ? CivilDate(localDate: activationDate) : nil,
            recurringFrequency: kind == .recurring ? frequency : nil,
            amountText: amountText,
            currencyCode: currencyCode,
            note: note
        )
    }

    private var isDirty: Bool {
        currentDraft != initialDraft
    }

    private var orderedCategories: [CategoryRecord] {
        categories.sorted { lhs, rhs in
            let lhsIndex = lhs.canonicalKey.flatMap { StarterCategories.order.firstIndex(of: $0) }
            let rhsIndex = rhs.canonicalKey.flatMap { StarterCategories.order.firstIndex(of: $0) }
            switch (lhsIndex, rhsIndex) {
            case let (l?, r?):
                if l != r { return l < r }
                return lhs.id.uuidString < rhs.id.uuidString
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil):
                let byName = lhs.name.compare(rhs.name, options: [.caseInsensitive])
                if byName != .orderedSame { return byName == .orderedAscending }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        }
    }

    var body: some View {
        Form {
            TypingDiagnosticsBodyCounter()

            if !issues.isEmpty {
                Section {
                    ForEach(issues, id: \.field) { issue in
                        Text(issue.message)
                            .foregroundStyle(.red)
                            .accessibilityLabel(issue.message)
                    }
                } header: {
                    Text("Check these fields")
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($errorSummaryFocused)
                }
            }

            Section("Commitment") {
                TextField("Name", text: $name)
                    .focused($focusedField, equals: .name)
                    .accessibilityLabel("Name, required")
                Picker("Category", selection: $selectedCategoryID) {
                    Text("Choose a category").tag(UUID?.none)
                    ForEach(orderedCategories) { category in
                        Text(category.name).tag(UUID?.some(category.id))
                    }
                }
                .accessibilityLabel("Category, required")
                Picker("Type", selection: $kind) {
                    Text("Choose a type").tag(CommitmentKind?.none)
                    Text("Once-off").tag(CommitmentKind?.some(.onceOff))
                    Text("Recurring").tag(CommitmentKind?.some(.recurring))
                }
                .accessibilityLabel("Type, required")
            }

            if kind == .onceOff {
                Section("Due date") {
                    DatePicker("Due date", selection: $onceOffDueDate, displayedComponents: .date)
                }
            } else if kind == .recurring {
                Section("Schedule") {
                    DatePicker("Starts", selection: $activationDate, displayedComponents: .date)
                    DatePicker("First due date", selection: $firstDueDate, displayedComponents: .date)
                    Picker("Repeats", selection: $frequency) {
                        Text("Choose how often").tag(RecurrenceFrequency?.none)
                        Text("Weekly").tag(RecurrenceFrequency?.some(.weekly))
                        Text("Fortnightly").tag(RecurrenceFrequency?.some(.fortnightly))
                        Text("Monthly").tag(RecurrenceFrequency?.some(.monthly))
                        Text("Yearly").tag(RecurrenceFrequency?.some(.yearly))
                    }
                }
            }

            Section("Amount (optional)") {
                TextField("Amount", text: $amountText)
                    .focused($focusedField, equals: .amount)
                    .keyboardType(.decimalPad)
                    .onAppear { if TypingDiagnostics.enabled { TypingDiagnostics.amountFieldAppearances += 1 } }
                    .onChange(of: amountText) { _, _ in if TypingDiagnostics.enabled { TypingDiagnostics.amountChanges += 1 } }
                Picker("Currency", selection: $currencyCode) {
                    Text("Choose a currency").tag(String?.none)
                    ForEach(CurrencyPrecision.supportedCodes, id: \.self) { code in
                        Text(code).tag(String?.some(code))
                    }
                }
            }

            Section("Note (optional)") {
                TextField("One-line note", text: $note)
                    .focused($focusedField, equals: .note)
            }

            if TypingDiagnostics.enabled {
                Section("Diagnostics") {
                    Text("bodies \(TypingDiagnostics.bodyEvaluations)")
                        .accessibilityIdentifier("DIAGBodies")
                    Text("amount appearances \(TypingDiagnostics.amountFieldAppearances)")
                        .accessibilityIdentifier("DIAGAmountAppearances")
                    Text("amount changes \(TypingDiagnostics.amountChanges)")
                        .accessibilityIdentifier("DIAGAmountChanges")
                }
            }
        }
        .navigationTitle(mode.title)
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(isDirty)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    if isDirty {
                        showingDiscardConfirmation = true
                    } else {
                        dismiss()
                    }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    save(allowDuplicate: false)
                }
            }
        }
        .onAppear {
            initialDraft = currentDraft
        }
        .alert("Possible duplicate", isPresented: $showingDuplicateAlert) {
            Button("Create anyway") {
                save(allowDuplicate: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if duplicateNames.count == 1 {
                Text("You already have an active commitment named \(duplicateNames[0]). Create a separate commitment, or cancel.")
            } else {
                Text("You already have active commitments with this name: \(duplicateNames.joined(separator: ", ")). Create a separate commitment, or cancel.")
            }
        }
        .alert("Period already completed", isPresented: Binding(
            get: { blockedPeriodMessage != nil },
            set: { if !$0 { blockedPeriodMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(blockedPeriodMessage ?? "")
        }
        .alert("Couldn't save", isPresented: Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveErrorMessage ?? "")
        }
        .confirmationDialog("Discard changes?", isPresented: $showingDiscardConfirmation, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) {
                dismiss()
            }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text("You have unsaved changes. Discarding loses what you entered.")
        }
    }

    private func save(allowDuplicate: Bool) {
        let draft = currentDraft
        let draftIssues = CommitmentDraftValidation.issues(in: draft)
        issues = draftIssues
        guard draftIssues.isEmpty, let validated = CommitmentDraftValidation.validated(draft) else {
            errorSummaryFocused = true
            return
        }

        do {
            switch mode {
            case .add:
                let created: CommitmentRecord
                if let creationHandler {
                    created = try creationHandler(validated, allowDuplicate)
                } else {
                    created = try CommitmentManagement.createCommitment(
                        validated,
                        allowDuplicate: allowDuplicate,
                        accountingDay: accountingDay,
                        in: modelContext
                    )
                }
                onSaved?(created)
            case .edit(let record):
                try CommitmentManagement.updateCommitment(
                    id: record.id,
                    with: validated,
                    allowDuplicate: allowDuplicate,
                    in: modelContext
                )
            }
            focusedField = nil
            dismiss()
        } catch CommitmentManagementError.possibleDuplicate(let names) {
            duplicateNames = names
            showingDuplicateAlert = true
        } catch CommitmentManagementError.dueDateInCompletedPeriod(let start, let end) {
            blockedPeriodMessage = "The accounting period containing that due date (\(start) to \(end)) has been completed. Completed accounts are not rewritten, so this due date cannot be used. Your entries are unchanged."
        } catch {
            saveErrorMessage = "The commitment could not be saved. Your entries are unchanged; try again. (\(error.localizedDescription))"
        }
    }
}
