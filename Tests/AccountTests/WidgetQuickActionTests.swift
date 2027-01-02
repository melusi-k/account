import Foundation
import SwiftData
import Testing
@testable import Account

/// AC-052: the pause/resume operations behind the widget quick actions, the performer's
/// stale-state handling and snapshot refresh, and the quick-action availability rule.
struct WidgetQuickActionTests {
    @MainActor
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    @MainActor
    private func makeDirectory() throws -> (URL, () -> Void) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("quick-action-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return (url, { try? FileManager.default.removeItem(at: url) })
    }

    /// A weekly recurring commitment anchored on Tuesday 5 January 2027 (the AC-014 fixture).
    @MainActor
    private func makeWeeklyCommitment(in container: ModelContainer) throws -> CommitmentRecord {
        let context = container.mainContext
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let category = try #require(
            context.fetch(FetchDescriptor<CategoryRecord>()).first(where: { $0.canonicalKey == "household" })
        )
        var draft = CommitmentDraft()
        draft.name = "Gym"
        draft.categoryID = category.id
        draft.kind = .recurring
        draft.recurringActivationDate = try date("2027-01-01")
        draft.recurringFirstDueDate = try date("2027-01-05")
        draft.recurringFrequency = .weekly
        return try CommitmentManagement.createCommitment(
            try #require(CommitmentDraftValidation.validated(draft)),
            accountingDay: 1,
            in: context
        )
    }

    @MainActor
    private func occurrences(
        for record: CommitmentRecord,
        in context: ModelContext,
        from: String,
        count: Int
    ) throws -> [String] {
        let pauses = try CommitmentManagement.storedPauseValues(for: record.id, in: context)
        return try RecurringOccurrences.upcoming(
            for: record, pauses: pauses, from: date(from), count: count
        ).map { $0.date.iso8601 }
    }

    @MainActor
    @Test("Pause starts inclusively and open-ended; occurrences from the start date are skipped")
    func pauseSkipsFromTheStartDateInclusively() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let record = try makeWeeklyCommitment(in: container)

        try CommitmentManagement.pauseCommitment(id: record.id, from: date("2027-01-12"), in: context)

        let pauses = try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>())
        #expect(pauses.count == 1)
        #expect(pauses.first?.startDateISO == "2027-01-12")
        #expect(pauses.first?.endDateISO == nil)
        #expect(try occurrences(for: record, in: context, from: "2027-01-01", count: 3) == ["2027-01-05"])
    }

    @MainActor
    @Test("Resume closes the open pause exclusively: the resume date is eligible again")
    func resumeClosesTheOpenPauseExclusively() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let record = try makeWeeklyCommitment(in: container)

        try CommitmentManagement.pauseCommitment(id: record.id, from: date("2027-01-12"), in: context)
        try CommitmentManagement.resumeCommitment(id: record.id, on: date("2027-01-26"), in: context)

        let pauses = try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>())
        #expect(pauses.count == 1)
        #expect(pauses.first?.endDateISO == "2027-01-26")
        // 12 and 19 January stay skipped; 26 January is due again; the anchor never moved.
        #expect(
            try occurrences(for: record, in: context, from: "2027-01-01", count: 3)
                == ["2027-01-05", "2027-01-26", "2027-02-02"]
        )
    }

    @MainActor
    @Test("Resuming no later than the pause started drops it: it never took effect")
    func resumeOnTheStartDayDropsThePause() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let record = try makeWeeklyCommitment(in: container)

        try CommitmentManagement.pauseCommitment(id: record.id, from: date("2027-01-12"), in: context)
        try CommitmentManagement.resumeCommitment(id: record.id, on: date("2027-01-12"), in: context)

        #expect(try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>()).isEmpty)
        #expect(
            try occurrences(for: record, in: context, from: "2027-01-01", count: 3)
                == ["2027-01-05", "2027-01-12", "2027-01-19"]
        )
    }

    @MainActor
    @Test("Pausing an already paused commitment throws and changes nothing")
    func pausingTwiceThrowsAndChangesNothing() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let record = try makeWeeklyCommitment(in: container)

        try CommitmentManagement.pauseCommitment(id: record.id, from: date("2027-01-12"), in: context)
        #expect(throws: CommitmentManagementError.commitmentAlreadyPaused) {
            try CommitmentManagement.pauseCommitment(id: record.id, from: date("2027-01-20"), in: context)
        }

        let pauses = try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>())
        #expect(pauses.count == 1)
        #expect(pauses.first?.startDateISO == "2027-01-12")
        #expect(pauses.first?.endDateISO == nil)
    }

    @MainActor
    @Test("Resuming a commitment with no open pause throws and changes nothing")
    func resumingWhenNotPausedThrows() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let record = try makeWeeklyCommitment(in: container)

        #expect(throws: CommitmentManagementError.commitmentNotPaused) {
            try CommitmentManagement.resumeCommitment(id: record.id, on: date("2027-01-26"), in: context)
        }
        #expect(try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>()).isEmpty)
    }

    @MainActor
    @Test("Pause rejects a once-off and an ended commitment")
    func pauseRejectsOnceOffAndEnded() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let category = try #require(
            context.fetch(FetchDescriptor<CategoryRecord>()).first(where: { $0.canonicalKey == "household" })
        )

        var onceOffDraft = CommitmentDraft()
        onceOffDraft.name = "December rates"
        onceOffDraft.categoryID = category.id
        onceOffDraft.kind = .onceOff
        onceOffDraft.onceOffDueDate = try date("2027-01-15")
        let onceOff = try CommitmentManagement.createCommitment(
            try #require(CommitmentDraftValidation.validated(onceOffDraft)),
            accountingDay: 1,
            in: context
        )
        #expect(throws: CommitmentManagementError.notARecurringCommitment) {
            try CommitmentManagement.pauseCommitment(id: onceOff.id, from: date("2027-01-01"), in: context)
        }

        let recurring = try makeWeeklyCommitment(in: container)
        try CommitmentManagement.endCommitment(id: recurring.id, effectiveEndDate: date("2027-01-20"), in: context)
        #expect(throws: CommitmentManagementError.commitmentEnded) {
            try CommitmentManagement.pauseCommitment(id: recurring.id, from: date("2027-01-01"), in: context)
        }
        #expect(try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>()).isEmpty)
    }

    @MainActor
    @Test("Pause empties a period's entry from the unfinished account; resume restores it")
    func pauseAndResumeReconcileTheUnfinishedAccount() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let record = try makeWeeklyCommitment(in: container)

        let period = try AccountingPeriod(startDate: date("2027-01-01"), endDate: date("2027-01-31"))
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let accountID = account.id
        func entryCount() throws -> Int {
            try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>(
                predicate: #Predicate { $0.workingAccountID == accountID }
            )).count
        }
        #expect(try entryCount() == 1)

        // Pausing from the period's first day leaves no eligible occurrence: the entry goes.
        try CommitmentManagement.pauseCommitment(id: record.id, from: date("2027-01-01"), in: context)
        #expect(try entryCount() == 0)

        // Resuming restores later occurrences, and the entry with them.
        try CommitmentManagement.resumeCommitment(id: record.id, on: date("2027-01-26"), in: context)
        #expect(try entryCount() == 1)
    }

    @MainActor
    @Test("Pause and resume never alter a completed account")
    func completedAccountsNeverChange() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let record = try makeWeeklyCommitment(in: container)

        let january = try #require(try AccountPersistenceOperations.startOrResumeWorkingAccount(
            periodStartDate: date("2027-01-01"),
            periodEndDate: date("2027-01-31"),
            eligibleCommitmentIDs: [record.id],
            in: context
        ))
        let entry = try #require(
            context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
                .first(where: { $0.workingAccountID == january.id })
        )
        try AccountPersistenceOperations.saveAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        _ = try AccountHistoryStore.complete(
            accountID: january.id,
            in: context,
            now: try #require(ISO8601DateFormatter().date(from: "2027-02-01T10:00:00Z"))
        )
        let snapshotsBefore = try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>())
        let snapshotEntriesBefore = try context.fetch(FetchDescriptor<CompletedAccountEntrySnapshotRecord>())

        try CommitmentManagement.pauseCommitment(id: record.id, from: date("2027-02-02"), in: context)
        try CommitmentManagement.resumeCommitment(id: record.id, on: date("2027-02-16"), in: context)

        let snapshotsAfter = try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>())
        let snapshotEntriesAfter = try context.fetch(FetchDescriptor<CompletedAccountEntrySnapshotRecord>())
        #expect(snapshotsAfter.count == snapshotsBefore.count)
        #expect(snapshotEntriesAfter.count == snapshotEntriesBefore.count)
        #expect(snapshotEntriesAfter.map(\.commitmentName) == snapshotEntriesBefore.map(\.commitmentName))
        #expect(snapshotEntriesAfter.map(\.answerRawValue) == snapshotEntriesBefore.map(\.answerRawValue))
    }

    // MARK: Performer

    private var day3: Int { CivilDate.today().addingDays(-3)?.day ?? 1 }

    /// A commitment due in the real current period so the snapshot publisher's
    /// real-today overview includes it.
    @MainActor
    private func makeCurrentPeriodCommitment(in container: ModelContainer) throws -> CommitmentRecord {
        let context = container.mainContext
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let category = try #require(
            context.fetch(FetchDescriptor<CategoryRecord>()).first(where: { $0.canonicalKey == "household" })
        )
        let today = CivilDate.today()
        let anchor = try #require(today.addingDays(-3))
        var draft = CommitmentDraft()
        draft.name = "Gym"
        draft.categoryID = category.id
        draft.kind = .recurring
        draft.recurringActivationDate = anchor
        draft.recurringFirstDueDate = anchor
        draft.recurringFrequency = .weekly
        let record = try CommitmentManagement.createCommitment(
            try #require(CommitmentDraftValidation.validated(draft)),
            accountingDay: day3,
            in: context
        )
        let period = try AccountingCalendarEngine.period(containing: today, accountingDay: day3)
        _ = try MonthlyAccountStore.begin(period: period, in: context)
        return record
    }

    @MainActor
    @Test("The performer applies the action, republishes and the snapshot offers the inverse action")
    func performerAppliesPauseAndRefreshesTheSnapshot() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let record = try makeCurrentPeriodCommitment(in: container)
        let (directory, cleanup) = try makeDirectory()
        defer { cleanup() }
        let store = SharedSnapshotStore(directory: directory)

        let outcome = WidgetQuickActionPerformer.perform(
            .pause,
            commitmentID: record.id,
            accountingDay: day3,
            in: context,
            today: CivilDate.today(),
            snapshotStore: store
        )

        #expect(outcome == .applied(action: .pause, commitmentName: "Gym"))
        let pauses = try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>())
        #expect(pauses.count == 1)
        #expect(pauses.first?.endDateISO == nil)

        let snapshot = try #require(store.read())
        let entry = try #require(snapshot.entries.first(where: { $0.commitmentID == record.id }))
        #expect(entry.isRecurring)
        #expect(entry.isPaused)
        #expect(entry.quickAction == .resume)
    }

    @MainActor
    @Test("A stale action fails safely, changes nothing and still refreshes the widget state")
    func staleActionFailsSafelyAndRefreshes() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try makeCurrentPeriodCommitment(in: container)
        let (directory, cleanup) = try makeDirectory()
        defer { cleanup() }
        let store = SharedSnapshotStore(directory: directory)

        // The row's commitment was deleted after the snapshot was generated.
        let outcome = WidgetQuickActionPerformer.perform(
            .pause,
            commitmentID: UUID(),
            accountingDay: 1,
            in: context,
            today: CivilDate.today(),
            snapshotStore: store
        )

        guard case .unavailable(let reason) = outcome else {
            Issue.record("Expected an unavailable outcome, got \(outcome)")
            return
        }
        #expect(reason.contains("no longer exists"))
        #expect(reason.contains("refreshed"))
        #expect(try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>()).isEmpty)
        // The refresh happened anyway, so the widget drops the dead row.
        #expect(store.read() != nil)
    }

    @MainActor
    @Test("A row without a commitment identity is view-only and its action does nothing")
    func missingIdentityIsUnavailable() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try makeCurrentPeriodCommitment(in: container)
        let (directory, cleanup) = try makeDirectory()
        defer { cleanup() }

        let outcome = WidgetQuickActionPerformer.perform(
            .resume,
            commitmentID: nil,
            accountingDay: 1,
            in: context,
            today: CivilDate.today(),
            snapshotStore: SharedSnapshotStore(directory: directory)
        )

        guard case .unavailable(let reason) = outcome else {
            Issue.record("Expected an unavailable outcome, got \(outcome)")
            return
        }
        #expect(reason.contains("out of date"))
        #expect(try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>()).isEmpty)
    }

    // MARK: Availability rule

    @Test("The quick-action rule: recurring entries pause or resume; everything else is view-only")
    func quickActionAvailability() {
        let id = UUID()
        let recurring = SharedSnapshotEntry(
            id: UUID(), name: "Gym", isAnswered: false, commitmentID: id, isRecurring: true
        )
        #expect(recurring.quickAction == .pause)
        let paused = SharedSnapshotEntry(
            id: UUID(), name: "Gym", isAnswered: false, commitmentID: id, isRecurring: true, isPaused: true
        )
        #expect(paused.quickAction == .resume)
        let onceOff = SharedSnapshotEntry(
            id: UUID(), name: "Rates", isAnswered: false, commitmentID: UUID(), isRecurring: false
        )
        #expect(onceOff.quickAction == nil)
        let legacy = SharedSnapshotEntry(id: UUID(), name: "Old row", isAnswered: false)
        #expect(legacy.quickAction == nil)
    }

    // MARK: The store that will not open

    /// #386's shape, in the widget: the intent used to open its own container with `try?` and
    /// return when that failed, so a quick action that could not reach the store did nothing and
    /// said nothing. This is the test that fails if that silence comes back.
    @Test("An intent whose store will not open reports it instead of returning as if it had worked")
    @MainActor
    func storeThatWillNotOpenIsReported() {
        var applied = false
        let outcome = WidgetQuickActionPerformer.runFromIntent(
            .pause,
            commitmentIDString: UUID().uuidString,
            openStore: { throw CocoaError(.fileReadNoSuchFile) },
            apply: { action, _, _, _ in
                applied = true
                return .applied(action: action, commitmentName: "Gym")
            }
        )

        #expect(outcome == .unavailable(reason: WidgetQuickActionPerformer.storeUnavailableReason))
        #expect(applied == false, "Nothing may be applied when the store did not open.")
    }

    @Test("An intent with a store applies the action and carries its outcome back")
    @MainActor
    func storeThatOpensAppliesTheAction() throws {
        let container = try makeContainer()
        let record = try makeWeeklyCommitment(in: container)
        var seen: (WidgetQuickAction, UUID?)?

        let outcome = WidgetQuickActionPerformer.runFromIntent(
            .pause,
            commitmentIDString: record.id.uuidString,
            openStore: { container },
            apply: { action, commitmentID, _, _ in
                seen = (action, commitmentID)
                return .applied(action: action, commitmentName: "Gym")
            }
        )

        #expect(outcome == .applied(action: .pause, commitmentName: "Gym"))
        #expect(seen?.0 == .pause)
        #expect(seen?.1 == record.id)
    }
}
