import SwiftData
import SwiftUI

/// The monthly walkthrough: one eligible commitment at a time, each with a kept,
/// not kept or partly kept answer and an optional one-line note. Every answer saves
/// before the app confirms it, and an unfinished account resumes at the first
/// unanswered commitment (AC-022, Decision 87). Nothing is inferred or defaulted;
/// unanswered commitments keep the account open (AC-024).
struct MonthlyWalkthroughView: View {
    let accountID: UUID

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("listGroupingEnabled") private var groupingEnabled = true
    @AppStorage("listSortPreference") private var sortStorageKey = "alphabetical"
    @AppStorage("accountingDay") private var accountingDay = 1

    @Query private var matches: [WorkingAccountRecord]

    @State private var entries: [WalkthroughEntry] = []
    @State private var currentIndex = 0
    @State private var noteDraft = WalkthroughNoteDraft()
    /// Whether the note field holds focus. Answering an entry reloads the page and rebuilds it
    /// under the keyboard; a field that loses focus there silently drops the rest of what is being
    /// typed, which is how the note ends up holding a prefix ("Paid from t" on run e95e68a). The
    /// field's identity is already pinned to the entry; this keeps the keyboard pointed at it too.
    @FocusState private var noteFieldFocused: Bool
    @State private var saveError: String?
    @State private var loadError: String?
    @State private var carryForwardEntry: WalkthroughEntry?
    @State private var showingCarryForwardForm = false
    @State private var confirmingCloseEntry: WalkthroughEntry?
    @State private var isCompleting = false
    @State private var completionError: String?
    @State private var completedSnapshotID: UUID?
    @State private var pendingChanges: [AmendmentFieldChange] = []
    @State private var latestCompletedSnapshotID: UUID?
    @State private var latestCompletedVersion: Int?

    init(accountID: UUID) {
        self.accountID = accountID
        _matches = Query(filter: #Predicate<WorkingAccountRecord> { $0.id == accountID })
    }

    private var sortPreference: CommitmentSortPreference {
        CommitmentSortPreference(storageKey: sortStorageKey) ?? .alphabetical
    }

    /// What the Live Activity may show (Decisions 61-62): period label, status, counts only.
    ///
    /// Read from the store through the same call the Settings card's figures come from, rather than
    /// counted from this view's loaded entries. Two builders of the same copy is how the Lock Screen
    /// and the Settings card came to disagree, and how an amendment could flip the status back.
    private func liveActivityContent(
        status: LiveActivityContent.LiveActivityAccountStatus? = nil
    ) -> LiveActivityContent? {
        guard var content = try? MonthlyAccountStore.liveActivityContent(
            workingAccountID: accountID,
            in: modelContext
        ) else { return nil }
        if let status { content.status = status }
        return content
    }

    private var amendmentStateLabel: String? {
        guard let account = matches.first, account.parentSnapshotID != nil else { return nil }
        return AccountVersionState.amendmentInProgress(version: account.versionNumber).label
    }

    private var periodLabel: String {
        guard let account = matches.first,
              let start = try? CivilDate(iso8601: account.periodStartDateISO),
              let end = try? CivilDate(iso8601: account.periodEndDateISO),
              let period = try? AccountingPeriod(startDate: start, endDate: end) else {
            return "Monthly account"
        }
        return MonthlyAccountEngine.periodLabel(period)
    }

    /// The note field's binding, so every set it receives is counted with the length it arrived
    /// carrying (issue #197): a field that receives 21 of 27 characters shows up here as a set of
    /// 21, which tells a lost keystroke apart from a field that was never fed.
    private var noteBinding: Binding<String> {
        Binding(
            get: { noteDraft.text },
            set: { newValue in
                AnswerPathTiming.shared.noteSet(length: newValue.count)
                AnswerPathTiming.shared.mark("noteBinding.set")
                noteDraft.text = newValue
            }
        )
    }

    private var carryForwardDialogBinding: Binding<Bool> {
        Binding(
            get: { carryForwardEntry != nil && !showingCarryForwardForm },
            set: { if !$0 { carryForwardEntry = nil } }
        )
    }

    private var closeAlertBinding: Binding<Bool> {
        Binding(
            get: { confirmingCloseEntry != nil },
            set: { if !$0 { confirmingCloseEntry = nil } }
        )
    }

    private var saveErrorBinding: Binding<Bool> {
        Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )
    }

    private var completionErrorBinding: Binding<Bool> {
        Binding(
            get: { completionError != nil },
            set: { if !$0 { completionError = nil } }
        )
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        // A Live Activity that vanished while its session is active was dismissed by the
        // user; record it so nothing recreates it this session (Decision 68).
        if phase == .active {
            LiveActivityEnvironment.coordinator.reconcileVisibility(sessionID: accountID)
        }
    }

    private var pageContent: some View {
        Group {
            if let loadError {
                ContentUnavailableView(
                    "Account unavailable",
                    systemImage: "exclamationmark.triangle",
                    description: Text(loadError)
                )
            } else if currentIndex < entries.count {
                entryPage(entries[currentIndex])
            } else {
                reviewPage
            }
        }
        .navigationTitle(amendmentStateLabel.map { "\(periodLabel) · \($0)" } ?? periodLabel)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $completedSnapshotID) { snapshotID in
            CompletedAccountDetailView(snapshotID: snapshotID)
        }
        .toolbar {
            if currentIndex < entries.count {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Review") {
                        saveNoteIfPossible()
                        currentIndex = entries.count
                    }
                }
            }
        }
        .onAppear(perform: initialLoad)
        .onChange(of: scenePhase) { _, phase in
            handleScenePhase(phase)
        }
    }

    private var dialogLayer: some View {
        pageContent
        .confirmationDialog(
            "Partly kept",
            isPresented: carryForwardDialogBinding,
            presenting: carryForwardEntry
        ) { entry in
            Button("Carry the rest forward") {
                showingCarryForwardForm = true
            }
            Button("Close the commitment", role: .destructive) {
                confirmingCloseEntry = entry
                carryForwardEntry = nil
            }
            Button("Decide later", role: .cancel) {
                carryForwardEntry = nil
            }
        } message: { entry in
            Text("You marked \(entry.name) partly kept. Carry the remaining obligation forward as a new commitment, or close this one? Your \(periodLabel) answer is kept either way.")
        }
        .sheet(isPresented: $showingCarryForwardForm, onDismiss: {
            carryForwardEntry = nil
            reloadEntries()
        }) {
            NavigationStack {
                if let entry = carryForwardEntry {
                    CommitmentFormView(
                        mode: .add,
                        prefill: carryForwardPrefill,
                        creationHandler: { validated, _ in
                            // The user confirmed the carried commitment's details; no
                            // remainder was calculated or assumed (AC-023). Replacement
                            // creation and the original's closure are one transaction:
                            // a failure throws back into the form, which shows it, and
                            // nothing is left half-carried.
                            try MonthlyAccountStore.carryForwardOnceOff(
                                replacement: validated,
                                endingOriginalID: entry.commitmentID,
                                accountingDay: accountingDay,
                                in: modelContext
                            )
                        }
                    )
                }
            }
        }
    }

    private var closeAlertLayer: some View {
        dialogLayer
        .alert(
            "Close commitment?",
            isPresented: closeAlertBinding,
            presenting: confirmingCloseEntry
        ) { entry in
            Button("Close commitment", role: .destructive) {
                do {
                    try MonthlyAccountStore.closeOnceOff(commitmentID: entry.commitmentID, in: modelContext)
                    reloadEntries()
                } catch {
                    saveError = "\(entry.name) could not be closed. Nothing changed; try again. \(error.localizedDescription)"
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text("\(entry.name) leaves the active list. Your \(periodLabel) answer stays recorded in this account.")
        }
    }

    var body: some View {
        // Issue #197: how many times this page is rebuilt, and which phase the app is in, so a
        // main-thread stall can be attributed to a render rather than guessed at.
        let _ = AnswerPathTiming.shared.noteRender()
        let _ = AnswerPathTiming.shared.mark("body.walkthrough")
        closeAlertLayer
        .alert(
            "Could not save",
            isPresented: saveErrorBinding
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveError ?? "")
        }
        .alert(
            "Could not complete",
            isPresented: completionErrorBinding
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(completionError ?? "")
        }
    }

    // MARK: Entry page

    @ViewBuilder
    private func entryPage(_ entry: WalkthroughEntry) -> some View {
        let _ = AnswerPathTiming.shared.mark("body.entryPage")
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Commitment \(currentIndex + 1) of \(entries.count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 6) {
                    Text(entry.name)
                        .font(.title2)
                        .fontWeight(.semibold)
                    Text(entry.categoryName)
                        .foregroundStyle(.secondary)
                    if !entry.eligibleOccurrenceDates.isEmpty {
                        Text(occurrenceSummary(entry))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let amount = entry.amountCanonical, let currency = entry.currencyCode {
                        Text("\(amount) \(currency)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if entry.isEnded {
                        Text("Ended")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(spacing: 10) {
                    ForEach(AccountAnswer.allCases, id: \.self) { answer in
                        Button {
                            select(answer, for: entry)
                        } label: {
                            Label(
                                answerLabel(answer),
                                systemImage: entry.answer == answer ? "checkmark.circle.fill" : "circle"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityAddTraits(entry.answer == answer ? .isSelected : [])
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    TextField("Optional one-line note", text: noteBinding, axis: .vertical)
                        .onAppear { AnswerPathTiming.shared.fieldAppeared() }
                        .onDisappear { AnswerPathTiming.shared.fieldDisappeared() }
                        .lineLimit(1...2)
                        // The field keeps its identity for as long as the same entry is on
                        // screen. Answering reloads the entries, and a field rebuilt under the
                        // keyboard loses focus and silently drops whatever is typed next.
                        .id(entry.id)
                        .focused($noteFieldFocused)
                        .textFieldStyle(.roundedBorder)
                        // The placeholder is the field's label, so a UI test that looks it up by that
                        // text loses the field the moment it holds a value. The identifier is the
                        // field's own name and does not change with its contents.
                        .accessibilityIdentifier("walkthrough.note")
                        .disabled(entry.answer == nil)
                        .onSubmit { saveNoteIfPossible() }
                    if entry.answer == nil {
                        Text("Choose an answer first; the note saves with it.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else if entry.lastSavedAt != nil {
                        Text("Saved")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack {
                    Button("Back") {
                        saveNoteIfPossible()
                        currentIndex = max(0, currentIndex - 1)
                        noteDraft.move(to: entries, at: currentIndex)
                    }
                    .disabled(currentIndex == 0)
                    Spacer()
                    Button(currentIndex + 1 < entries.count ? "Next" : "Review") {
                        saveNoteIfPossible()
                        currentIndex += 1
                        noteDraft.move(to: entries, at: currentIndex)
                    }
                }

                if AnswerPathTiming.shared.isEnabled {
                    // Issue #197 evidence: what the app itself measured for the last answer, in one
                    // line a UI test can read. Below the buttons so it moves no control, and only
                    // under the launch flag.
                    Text(AnswerPathTiming.shared.report)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("walkthrough.answerTiming")
                }
            }
            .padding()
        }
        .onChange(of: currentIndex) { _, _ in
            noteDraft.move(to: entries, at: currentIndex)
        }
    }

    // MARK: Review page

    @ViewBuilder
    private var reviewPage: some View {
        List {
            Section {
                ForEach(entries) { entry in
                    Button {
                        currentIndex = entries.firstIndex(of: entry) ?? 0
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(entry.name)
                                Spacer()
                                Text(entry.answer.map(answerLabel) ?? "Unanswered")
                                    .foregroundStyle(entry.answer == nil ? .orange : .secondary)
                            }
                            if let note = entry.note, !note.isEmpty {
                                Text(note)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            if MonthlyAccountEngine.requiresOnceOffDecision(entry) {
                                Text("Needs a decision: carry forward or close")
                                    .font(.footnote)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }
            } header: {
                Text(periodLabel)
            }

            let undecided = entries.filter { MonthlyAccountEngine.requiresOnceOffDecision($0) }
            if !undecided.isEmpty {
                Section("Decisions to make") {
                    ForEach(undecided) { entry in
                        Button("Carry forward or close \(entry.name)") {
                            carryForwardEntry = entry
                        }
                    }
                }
            }

            if matches.first?.parentSnapshotID != nil {
                Section {
                    if let latestCompletedSnapshotID {
                        NavigationLink {
                            CompletedAccountDetailView(snapshotID: latestCompletedSnapshotID)
                        } label: {
                            Text(AccountVersionState.latestCompleted(version: latestCompletedVersion ?? 1).label)
                        }
                    }
                    Button("Save and close") {
                        dismiss()
                    }
                } header: {
                    Text("Amendment in progress")
                } footer: {
                    Text("Answers save as you go. The latest completed version stays the record until this amendment is completed.")
                }
            }

            if matches.first?.parentSnapshotID != nil && !pendingChanges.isEmpty {
                Section("Changed fields") {
                    ForEach(pendingChanges, id: \.fieldKey) { change in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(change.commitmentName) · \(change.fieldLabel)")
                                .font(.subheadline)
                            Text("\(change.before ?? "None") → \(change.after ?? "None")")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section {
                if MonthlyAccountEngine.canComplete(entries) {
                    Button {
                        completeAccount()
                    } label: {
                        HStack {
                            Text(matches.first?.parentSnapshotID != nil ? "Complete amendment" : "Complete account")
                            if isCompleting {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isCompleting)
                    Text("Completion is atomic: it creates one immutable version and cannot be half-saved.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    let remaining = entries.count(where: { $0.answer == nil })
                    Text("\(remaining) still unanswered. The account stays open until every commitment has an answer; nothing is filled in for you.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func completeAccount() {
        isCompleting = true
        Task { await finishCompletion() }
    }

    /// Gathers rates first (only when a foreign currency is involved), then completes in
    /// one store transaction that freezes the conversion. Offline or provider failure never
    /// blocks completion: the total becomes partial or unavailable (AC-028).
    private func finishCompletion() async {
        let conversion = await CompletionConversionLoader.input(entries: entries)
        do {
            let snapshot = try AccountHistoryStore.complete(
                accountID: accountID,
                in: modelContext,
                conversion: conversion
            )
            completedSnapshotID = snapshot.id
            if let content = liveActivityContent(status: .completed) {
                LiveActivityEnvironment.coordinator.sessionCompleted(sessionID: accountID, content: content)
            }
            SharedSnapshotPublisher.publish(in: modelContext, accountingDay: accountingDay)
        } catch AccountHistoryStoreError.unansweredEntriesRemaining(let count) {
            completionError = "\(count) commitment(s) still need an answer before completion."
        } catch AccountHistoryStoreError.unsavedChangesMustBeSaved {
            completionError = "You have unsaved changes elsewhere. Save or discard those edits, then try completing this account again. This account is still open."
        } catch {
            completionError = "Completion did not finish, so nothing was completed. Your answers are saved and the account is still open; try again. \(error.localizedDescription)"
        }
        isCompleting = false
    }

    // MARK: Actions

    private func initialLoad() {
        do {
            entries = try MonthlyAccountStore.walkthroughEntries(
                for: accountID,
                sort: sortPreference,
                groupingEnabled: groupingEnabled,
                in: modelContext
            )
            currentIndex = MonthlyAccountEngine.resumeIndex(of: entries)
            noteDraft.move(to: entries, at: currentIndex)
            pendingChanges = (try? AccountHistoryStore.pendingChanges(workingAccountID: accountID, in: modelContext)) ?? []
            loadLatestCompleted()
            loadError = nil
            // Opening the walkthrough is the user beginning (or resuming) accounting for this
            // session (Decision 65/69). Reopening refreshes rather than restarts.
            if let content = liveActivityContent() {
                LiveActivityEnvironment.coordinator.sessionBegan(sessionID: accountID, content: content)
            }
            SharedSnapshotPublisher.publish(in: modelContext, accountingDay: accountingDay)
        } catch {
            loadError = "The account could not be opened. \(error.localizedDescription)"
        }
    }

    private func reloadEntries() {
        let noteHadFocus = noteFieldFocused
        do {
            entries = try MonthlyAccountStore.walkthroughEntries(
                for: accountID,
                sort: sortPreference,
                groupingEnabled: groupingEnabled,
                in: modelContext
            )
            currentIndex = min(currentIndex, entries.count)
            noteDraft.adoptReload(entries, at: currentIndex)
            pendingChanges = (try? AccountHistoryStore.pendingChanges(workingAccountID: accountID, in: modelContext)) ?? []
            loadLatestCompleted()
            restoreNoteFocus(noteHadFocus)
        } catch {
            loadError = "The account could not be reloaded. \(error.localizedDescription)"
        }
    }

    private func select(_ answer: AccountAnswer, for entry: WalkthroughEntry) {
        let noteHadFocus = noteFieldFocused
        // Issue #197: every step of an answer is timed, so one run says which of them holds the main
        // thread while a note is being typed. Silent unless the app was launched with the flag.
        let timing = AnswerPathTiming.shared
        timing.beginAnswer()
        do {
            // Issue #197: the note's length at the moment it is saved. A short note here means the
            // field never received the characters; a full one means the loss is after the save.
            timing.noteStored(length: noteDraft.text.count)
            try timing.measure("recordAnswer") {
                try MonthlyAccountStore.recordAnswer(
                    entryID: entry.id,
                    answer: answer,
                    note: noteDraft.text,
                    in: modelContext
                )
            }
            let index = currentIndex
            entries = try timing.measure("reloadEntries") {
                try MonthlyAccountStore.walkthroughEntries(
                    for: accountID,
                    sort: sortPreference,
                    groupingEnabled: groupingEnabled,
                    in: modelContext
                )
            }
            currentIndex = min(index, entries.count)
            noteDraft.adoptReload(entries, at: currentIndex)
            pendingChanges = timing.measure("pendingChanges") {
                (try? AccountHistoryStore.pendingChanges(workingAccountID: accountID, in: modelContext)) ?? []
            }
            restoreNoteFocus(noteHadFocus)
            if currentIndex < entries.count,
               MonthlyAccountEngine.requiresOnceOffDecision(entries[currentIndex]) {
                carryForwardEntry = entries[currentIndex]
            }
            // The progress update is pushed by LiveActivityProgressSync, which watches the store;
            // this screen no longer writes the activity's copy itself, so there is one writer.
            timing.measure("snapshotPublish") {
                SharedSnapshotPublisher.publish(in: modelContext, accountingDay: accountingDay)
            }
        } catch {
            saveError = "The answer could not be saved. Nothing was stored; try again. \(error.localizedDescription)"
        }
    }

    /// Put focus back on the note field after a reload rebuilt the page under the keyboard.
    /// Only restores focus that was already there: this never steals it from anywhere else.
    private func restoreNoteFocus(_ hadFocus: Bool) {
        guard hadFocus else { return }
        AnswerPathTiming.shared.mark("restoreNoteFocus")
        Task { @MainActor in
            noteFieldFocused = true
        }
    }

    /// The latest completed version of this amendment's lineage, for the persistent
    /// "Latest completed · Version N" reference the BL-05 contract requires (section 2.5).
    private func loadLatestCompleted() {
        guard let account = matches.first, account.parentSnapshotID != nil else {
            latestCompletedSnapshotID = nil
            latestCompletedVersion = nil
            return
        }
        let versions = (try? AccountHistoryStore.completedVersions(
            lineageKey: account.periodLineageKey,
            in: modelContext
        )) ?? []
        let latest = versions.max { $0.versionNumber < $1.versionNumber }
        latestCompletedSnapshotID = latest?.id
        latestCompletedVersion = latest?.versionNumber
    }

    private func saveNoteIfPossible() {
        guard currentIndex < entries.count, let answer = entries[currentIndex].answer else { return }
        // Issue #197: this is where the note itself is saved, so this is the length that matters.
        AnswerPathTiming.shared.noteStored(length: noteDraft.text.count)
        let entry = entries[currentIndex]
        do {
            try MonthlyAccountStore.recordAnswer(
                entryID: entry.id,
                answer: answer,
                note: noteDraft.text,
                in: modelContext
            )
            reloadEntries()
        } catch {
            saveError = "The note could not be saved. \(error.localizedDescription)"
        }
    }

    private var carryForwardPrefill: CommitmentDraft {
        var draft = CommitmentDraft()
        draft.name = carryForwardEntry?.name ?? ""
        draft.currencyCode = carryForwardEntry?.currencyCode
        // The amount stays blank: the remaining amount is confirmed by the user, never
        // assumed from the original (AC-023).
        return draft
    }

    private func occurrenceSummary(_ entry: WalkthroughEntry) -> String {
        let dates = entry.eligibleOccurrenceDates.map { "\($0.day)/\($0.month)" }
        switch entry.kind {
        case .onceOff:
            return "Due \(dates.first ?? "")"
        case .recurring:
            return dates.count == 1 ? "Due \(dates[0])" : "Due \(dates.joined(separator: ", "))"
        }
    }

    private func answerLabel(_ answer: AccountAnswer) -> String {
        switch answer {
        case .kept: return "Kept"
        case .notKept: return "Not kept"
        case .partlyKept: return "Partly kept"
        }
    }
}
