import Foundation
import SwiftData
import Testing
@testable import Account

struct AccountHistoryEngineTests {
    @Test("Field changes encode deterministically and decode with explicit absence intact")
    func fieldChangesRoundTrip() throws {
        let changes = [
            AmendmentFieldChange(fieldKey: "entry.A.answer", fieldLabel: "Answer", commitmentName: "Aardvark", before: "Not kept", after: "Partly kept"),
            AmendmentFieldChange(fieldKey: "entry.A.note", fieldLabel: "Note", commitmentName: "Aardvark", before: nil, after: "Paid half")
        ]
        let json = try AccountHistoryEngine.encodeFieldChanges(changes)
        let decoded = try AccountHistoryEngine.decodeFieldChanges(json)
        #expect(decoded == changes)
        #expect(decoded[0].commitmentName == "Aardvark")
        #expect(decoded[1].before == nil)
        #expect(decoded[1].after == "Paid half")
    }

    @Test("Events stored before changes carried a commitment name still decode, never rewritten")
    func legacyFieldChangesDecodeWithFallbackName() throws {
        // A payload in the original shape: no commitmentName key. Stored events are never
        // rewritten, so they must keep decoding with a neutral fallback name.
        let legacy = """
        {"formatVersion":1,"changes":[{"after":"Partly kept","before":"Not kept","fieldKey":"entry.A.answer","fieldLabel":"Answer"}]}
        """
        let decoded = try AccountHistoryEngine.decodeFieldChanges(legacy)
        #expect(decoded.count == 1)
        #expect(decoded[0].commitmentName == "Commitment")
        #expect(decoded[0].before == "Not kept")
        #expect(decoded[0].after == "Partly kept")
    }

    @Test("The diff reports only changed answer/note fields, never source-commitment edits")
    func diffReportsChangedFields() throws {
        let id = UUID()
        let other = UUID()
        let changes = AccountHistoryEngine.diff(
            snapshotEntries: [
                (commitmentID: id, name: "Aardvark", answer: AccountAnswer.notKept, note: nil),
                (commitmentID: other, name: "Zebra", answer: AccountAnswer.kept, note: "fine")
            ],
            workingEntries: [
                (commitmentID: id, answer: AccountAnswer.partlyKept, note: "half"),
                (commitmentID: other, answer: AccountAnswer.kept, note: "fine")
            ]
        )
        #expect(changes.count == 2)
        #expect(changes.allSatisfy { $0.fieldKey.contains(id.uuidString) })
        #expect(changes.map(\.fieldLabel).sorted() == ["Answer", "Note"])
        // Every change carries the frozen commitment name so history stays unambiguous.
        #expect(changes.allSatisfy { $0.commitmentName == "Aardvark" })
        #expect(changes.first { $0.fieldLabel == "Answer" }?.before == "Not kept")
        #expect(changes.first { $0.fieldLabel == "Answer" }?.after == "Partly kept")
        #expect(changes.first { $0.fieldLabel == "Note" }?.before == nil)
    }

    @Test("Version state labels match the contract wording")
    func stateLabels() {
        #expect(AccountVersionState.latestCompleted(version: 2).label == "Latest completed · Version 2")
        #expect(AccountVersionState.previousCompleted(version: 1).label == "Previous completed · Version 1")
        #expect(AccountVersionState.amendmentInProgress(version: 3).label == "Amendment in progress · Version 3")
        #expect(AccountHistoryEngine.latestCompletedVersion([1, 3, 2]) == 3)
        #expect(AccountHistoryEngine.latestCompletedVersion([]) == nil)
    }
}

struct AccountHistoryStoreTests {
    @MainActor
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV1.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    @MainActor
    private func category(_ container: ModelContainer) throws -> CategoryRecord {
        let context = container.mainContext
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        return try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
    }

    @MainActor
    private func onceOff(
        _ container: ModelContainer,
        name: String,
        due: String,
        amount: String = ""
    ) throws -> CommitmentRecord {
        let category = try category(container)
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date(due)
        draft.amountText = amount
        draft.currencyCode = amount.isEmpty ? nil : "ZAR"
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        return try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: container.mainContext)
    }

    @MainActor
    @discardableResult
    private func completedJanuaryAccount(
        _ container: ModelContainer,
        now: Date = Date(timeIntervalSince1970: 1_800_000_000)
    ) throws -> CompletedAccountSnapshotRecord {
        let context = container.mainContext
        let period = try AccountingCalendarEngine.period(containing: date("2027-01-15"), accountingDay: 1)
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        for entry in entries {
            let answer: AccountAnswer = entry.name == "Aardvark" ? .kept : .notKept
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: answer, note: nil, in: context)
        }
        return try AccountHistoryStore.complete(accountID: account.id, in: context, now: now)
    }

    @MainActor
    private func workingAccount(_ container: ModelContainer, id: UUID) throws -> WorkingAccountRecord {
        try #require(container.mainContext.fetch(FetchDescriptor<WorkingAccountRecord>(
            predicate: #Predicate { $0.id == id }
        )).first)
    }

    @MainActor
    @Test("Completion creates an immutable snapshot with frozen entry details")
    func completionCreatesSnapshot() throws {
        let container = try makeContainer()
        _ = try onceOff(container, name: "Aardvark", due: "2027-01-10", amount: "100")
        _ = try onceOff(container, name: "Zebra", due: "2027-01-20")
        let snapshot = try completedJanuaryAccount(container)

        #expect(snapshot.versionNumber == 1)
        let entries = try AccountHistoryStore.snapshotEntries(snapshotID: snapshot.id, in: container.mainContext)
        #expect(entries.count == 2)
        #expect(entries[0].commitmentName == "Aardvark")
        #expect(entries[0].answerRawValue == "kept")
        #expect(entries[0].amountCanonical == "100")
        #expect(entries[0].currencyCode == "ZAR")
        #expect(entries[1].answerRawValue == "notKept")

        let account = try workingAccount(container, id: snapshot.sourceWorkingAccountID)
        #expect(account.statusRawValue == "completed")
        #expect(account.completedSnapshotID == snapshot.id)
    }

    @MainActor
    @Test("Completion is blocked while any entry is unanswered; nothing is written")
    func completionBlockedWhileUnanswered() throws {
        let container = try makeContainer()
        _ = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        _ = try onceOff(container, name: "Zebra", due: "2027-01-20")
        let context = container.mainContext
        let period = try AccountingCalendarEngine.period(containing: date("2027-01-15"), accountingDay: 1)
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        try MonthlyAccountStore.recordAnswer(entryID: entries[0].id, answer: .kept, note: nil, in: context)

        #expect(throws: AccountHistoryStoreError.unansweredEntriesRemaining(1)) {
            try AccountHistoryStore.complete(accountID: account.id, in: context)
        }
        #expect(try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>()).isEmpty)
        #expect(try workingAccount(container, id: account.id).statusRawValue == "inProgress")
    }

    @MainActor
    @Test("AC-026: a repeated completion resolves to the same snapshot and never duplicates")
    func completionRetryIsIdempotent() throws {
        let container = try makeContainer()
        _ = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        let snapshot = try completedJanuaryAccount(container)

        let retry = try AccountHistoryStore.complete(
            accountID: snapshot.sourceWorkingAccountID,
            in: container.mainContext
        )
        #expect(retry.id == snapshot.id)
        #expect(try container.mainContext.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>()).count == 1)
    }

    @MainActor
    @Test("AC-010/AC-025: editing, ending or deleting source commitments never mutates the snapshot")
    func snapshotIndependentOfSourceChanges() throws {
        let container = try makeContainer()
        let aardvark = try onceOff(container, name: "Aardvark", due: "2027-01-10", amount: "100")
        let zebra = try onceOff(container, name: "Zebra", due: "2027-01-20")
        let snapshot = try completedJanuaryAccount(container)
        let context = container.mainContext

        // Edit, end and delete the sources after completion.
        let category = try category(container)
        var draft = CommitmentDraft()
        draft.name = "Aardvark renamed"
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2027-01-10")
        draft.amountText = "999"
        draft.currencyCode = "ZAR"
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        try CommitmentManagement.updateCommitment(id: aardvark.id, with: validated, in: context)
        try CommitmentManagement.endCommitment(id: zebra.id, effectiveEndDate: date("2027-01-20"), in: context)
        try AccountPersistenceOperations.deleteCommitment(id: zebra.id, in: context)

        let entries = try AccountHistoryStore.snapshotEntries(snapshotID: snapshot.id, in: context)
        #expect(entries.count == 2)
        #expect(entries[0].commitmentName == "Aardvark")
        #expect(entries[0].amountCanonical == "100")
        #expect(entries[1].commitmentName == "Zebra")
        #expect(entries[1].answerRawValue == "notKept")
    }

    @MainActor
    @Test("AC-025: reopening creates a separate working amendment seeded from the snapshot; repeats never duplicate")
    func reopenCreatesSingleWorkingAmendment() throws {
        let container = try makeContainer()
        _ = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        let snapshot = try completedJanuaryAccount(container)
        let context = container.mainContext

        let amendment = try AccountHistoryStore.reopen(snapshotID: snapshot.id, in: context)
        #expect(amendment.id != snapshot.sourceWorkingAccountID)
        #expect(amendment.versionNumber == 2)
        #expect(amendment.parentSnapshotID == snapshot.id)
        #expect(amendment.statusRawValue == "inProgress")

        // Seeded with the recorded answers, editable from there.
        let entries = try MonthlyAccountStore.walkthroughEntries(for: amendment.id, sort: .alphabetical, in: context)
        #expect(entries.count == 1)
        #expect(entries[0].answer == .kept)

        // Repeated reopen/resume returns the same working amendment.
        let again = try AccountHistoryStore.reopen(snapshotID: snapshot.id, in: context)
        #expect(again.id == amendment.id)
        let inProgress = try context.fetch(FetchDescriptor<WorkingAccountRecord>(
            predicate: #Predicate { $0.statusRawValue == "inProgress" }
        ))
        #expect(inProgress.count == 1)

        // The completed version is untouched and still authoritative in Past Accounts.
        let overviews = try AccountHistoryStore.pastAccountOverviews(in: context)
        #expect(overviews.count == 1)
        #expect(overviews[0].latestSnapshotID == snapshot.id)
        #expect(overviews[0].amendmentInProgressAccountID == amendment.id)
        #expect(overviews[0].amendmentInProgressVersion == 2)
    }

    @MainActor
    @Test("AC-025/AC-026: completing an amendment creates exactly one new version with field-level events")
    func amendmentCompletionCreatesVersionAndEvents() throws {
        let container = try makeContainer()
        _ = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        _ = try onceOff(container, name: "Zebra", due: "2027-01-20")
        let snapshotV1 = try completedJanuaryAccount(container)
        let context = container.mainContext

        let amendment = try AccountHistoryStore.reopen(snapshotID: snapshotV1.id, in: context)
        let entries = try MonthlyAccountStore.walkthroughEntries(for: amendment.id, sort: .alphabetical, in: context)
        let zebra = try #require(entries.first { $0.name == "Zebra" })
        try MonthlyAccountStore.recordAnswer(
            entryID: zebra.id, answer: .partlyKept, note: "Paid half", in: context
        )

        let completionTime = Date(timeIntervalSince1970: 1_800_100_000)
        let snapshotV2 = try AccountHistoryStore.complete(
            accountID: amendment.id, in: context, now: completionTime
        )
        #expect(snapshotV2.versionNumber == 2)
        #expect(snapshotV2.parentSnapshotID == snapshotV1.id)
        #expect(snapshotV2.completedAt == completionTime)

        // Exactly one new version; the lineage has two completed versions.
        let versions = try AccountHistoryStore.completedVersions(
            lineageKey: snapshotV1.periodLineageKey, in: context
        )
        #expect(versions.map(\.versionNumber) == [2, 1])

        // Field-level event: answer change with before/after, note change with explicit absence.
        let events = try AccountHistoryStore.amendmentEvents(
            lineageKey: snapshotV1.periodLineageKey, in: context
        )
        #expect(events.count == 1)
        let event = try #require(events.first)
        #expect(event.fromSnapshotID == snapshotV1.id)
        #expect(event.toSnapshotID == snapshotV2.id)
        #expect(event.workingAccountID == amendment.id)
        #expect(event.occurredAt == completionTime)
        let changes = try AccountHistoryEngine.decodeFieldChanges(event.fieldChangesJSON)
        #expect(changes.count == 2)
        let answerChange = try #require(changes.first { $0.fieldLabel == "Answer" })
        #expect(answerChange.commitmentName == "Zebra")
        #expect(answerChange.before == "Not kept")
        #expect(answerChange.after == "Partly kept")
        let noteChange = try #require(changes.first { $0.fieldLabel == "Note" })
        #expect(noteChange.commitmentName == "Zebra")
        #expect(noteChange.before == nil)
        #expect(noteChange.after == "Paid half")

        // Version 1 remains inspectable and unchanged; version 2 is authoritative.
        let v1Entries = try AccountHistoryStore.snapshotEntries(snapshotID: snapshotV1.id, in: context)
        #expect(v1Entries.first { $0.commitmentName == "Zebra" }?.answerRawValue == "notKept")
        let v2Entries = try AccountHistoryStore.snapshotEntries(snapshotID: snapshotV2.id, in: context)
        #expect(v2Entries.first { $0.commitmentName == "Zebra" }?.answerRawValue == "partlyKept")
        let overviews = try AccountHistoryStore.pastAccountOverviews(in: context)
        #expect(overviews[0].latestSnapshotID == snapshotV2.id)
        #expect(overviews[0].amendmentInProgressAccountID == nil)

        // A repeated completion of the same amendment does not duplicate the version.
        let retry = try AccountHistoryStore.complete(accountID: amendment.id, in: context)
        #expect(retry.id == snapshotV2.id)
        #expect(try AccountHistoryStore.completedVersions(
            lineageKey: snapshotV1.periodLineageKey, in: context
        ).count == 2)
    }

    @MainActor
    @Test("Only the latest completed version may be amended; reopening an older one is refused")
    func reopenOlderVersionIsRefused() throws {
        let container = try makeContainer()
        _ = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        _ = try onceOff(container, name: "Zebra", due: "2027-01-20")
        let snapshotV1 = try completedJanuaryAccount(container)
        let context = container.mainContext

        // Complete a second version so version 1 is no longer the latest. (Reopen seeds
        // every answer from the snapshot, so the amendment is immediately completable.)
        let amendment = try AccountHistoryStore.reopen(snapshotID: snapshotV1.id, in: context)
        let snapshotV2 = try AccountHistoryStore.complete(accountID: amendment.id, in: context)
        #expect(snapshotV2.versionNumber == 2)

        // Reopening the older version is refused by the store and forks no new version.
        #expect(throws: AccountHistoryStoreError.notLatestCompletedVersion(latestVersion: 2)) {
            try AccountHistoryStore.reopen(snapshotID: snapshotV1.id, in: context)
        }
        #expect(try context.fetch(FetchDescriptor<WorkingAccountRecord>(
            predicate: #Predicate { $0.statusRawValue == "inProgress" }
        )).isEmpty)
        #expect(try AccountHistoryStore.completedVersions(
            lineageKey: snapshotV1.periodLineageKey, in: context
        ).count == 2)

        // The latest version still amends normally.
        let next = try AccountHistoryStore.reopen(snapshotID: snapshotV2.id, in: context)
        #expect(next.versionNumber == 3)
        #expect(next.parentSnapshotID == snapshotV2.id)
    }

    @MainActor
    @Test("Amendment entries show the parent snapshot's frozen details, not later source edits")
    func amendmentEntriesUseFrozenSnapshotDetails() throws {
        let container = try makeContainer()
        let aardvark = try onceOff(container, name: "Aardvark", due: "2027-01-10", amount: "100")
        let snapshot = try completedJanuaryAccount(container)
        let context = container.mainContext

        // Edit the source commitment after completion: name, amount and due date change.
        let category = try category(container)
        var draft = CommitmentDraft()
        draft.name = "Aardvark renamed"
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2027-01-12")
        draft.amountText = "999"
        draft.currencyCode = "ZAR"
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        try CommitmentManagement.updateCommitment(id: aardvark.id, with: validated, in: context)

        let amendment = try AccountHistoryStore.reopen(snapshotID: snapshot.id, in: context)
        let entries = try MonthlyAccountStore.walkthroughEntries(for: amendment.id, sort: .alphabetical, in: context)
        let entry = try #require(entries.first)
        // Everything displayed comes from the frozen snapshot, not the edited source.
        #expect(entry.name == "Aardvark")
        #expect(entry.amountCanonical == "100")
        #expect(entry.dueDate?.iso8601 == "2027-01-10")
        #expect(entry.eligibleOccurrenceDates.map(\.iso8601) == ["2027-01-10"])
        #expect(entry.answer == .kept)
        #expect(!entry.isEnded)
    }

    @MainActor
    @Test("An amendment stays reviewable after a source commitment is deleted (frozen fallback)")
    func amendmentFallbackForDeletedSource() throws {
        let container = try makeContainer()
        let aardvark = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        let snapshot = try completedJanuaryAccount(container)
        let context = container.mainContext

        try AccountPersistenceOperations.deleteCommitment(id: aardvark.id, in: context)
        let amendment = try AccountHistoryStore.reopen(snapshotID: snapshot.id, in: context)

        let entries = try MonthlyAccountStore.walkthroughEntries(for: amendment.id, sort: .alphabetical, in: context)
        #expect(entries.count == 1)
        #expect(entries[0].name == "Aardvark")
        #expect(entries[0].answer == .kept)
        // The ended badge is frozen at completion: the commitment was active then, and
        // deleting it afterwards changes nothing the amendment displays.
        #expect(!entries[0].isEnded)
    }

    @MainActor
    @Test("reopen refuses an in-progress amendment parented to a different snapshot")
    func reopenRejectsInconsistentAmendmentParent() throws {
        let container = try makeContainer()
        _ = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        let snapshotV1 = try completedJanuaryAccount(container)
        let context = container.mainContext

        // An amendment parented to version 1 is in progress...
        let amendment = try AccountHistoryStore.reopen(snapshotID: snapshotV1.id, in: context)
        #expect(amendment.versionNumber == 2)

        // ...and a newer completed version exists (seeded directly, the state a failed
        // historical write could leave behind).
        let snapshotV2 = CompletedAccountSnapshotRecord(
            calendarIdentity: "primary",
            periodStartDateISO: "2027-01-01",
            periodEndDateISO: "2027-01-31",
            versionNumber: 2,
            completedAt: Date(timeIntervalSince1970: 1_800_200_000),
            sourceWorkingAccountID: UUID()
        )
        context.insert(snapshotV2)
        try context.save()

        // Reopening the latest version must NOT resume the v1-parented amendment: its
        // changes belong to version 1, so the store refuses instead of misattributing.
        #expect(throws: AccountHistoryStoreError.inconsistentAmendmentInProgress(
            amendmentVersion: 2,
            parentVersion: 2
        )) {
            try AccountHistoryStore.reopen(snapshotID: snapshotV2.id, in: context)
        }
        // Nothing is created or mutated: the v1 amendment stays the only in-progress one.
        let inProgress = try context.fetch(FetchDescriptor<WorkingAccountRecord>(
            predicate: #Predicate { $0.statusRawValue == "inProgress" }
        ))
        #expect(inProgress.count == 1)
        #expect(inProgress.first?.id == amendment.id)
    }

    @MainActor
    @Test("The ended state shown in an amendment is frozen at completion")
    func amendmentEntriesFreezeEndedStateAtCompletion() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let period = try AccountingCalendarEngine.period(containing: date("2027-01-15"), accountingDay: 1)

        // Aardvark is active at completion and ended afterwards: the amendment must not
        // pick the ending up.
        let active = try onceOff(container, name: "Aardvark", due: "2027-01-10")

        // Zebra is ended mid-period before completion: that ending is part of the record.
        let category = try category(container)
        var draft = CommitmentDraft()
        draft.name = "Zebra"
        draft.categoryID = category.id
        draft.kind = .recurring
        draft.recurringActivationDate = try date("2027-01-01")
        draft.recurringFirstDueDate = try date("2027-01-01")
        draft.recurringFrequency = .weekly
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let endedEarly = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)

        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        try CommitmentManagement.endCommitment(
            id: endedEarly.id, effectiveEndDate: date("2027-01-15"), in: context
        )
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(entries.count == 2)
        for entry in entries {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        let snapshot = try AccountHistoryStore.complete(accountID: account.id, in: context)

        // End the other commitment AFTER completion.
        try CommitmentManagement.endCommitment(
            id: active.id, effectiveEndDate: date("2027-01-10"), in: context
        )

        let amendment = try AccountHistoryStore.reopen(snapshotID: snapshot.id, in: context)
        let amendmentEntries = try MonthlyAccountStore.walkthroughEntries(
            for: amendment.id, sort: .alphabetical, in: context
        )
        let aardvark = try #require(amendmentEntries.first { $0.name == "Aardvark" })
        let zebra = try #require(amendmentEntries.first { $0.name == "Zebra" })
        #expect(!aardvark.isEnded) // frozen: active at completion, ended afterwards
        #expect(zebra.isEnded)     // frozen: already ended at completion
    }

    @MainActor
    @Test("Past Accounts lists only lineages with completed versions, newest period first")
    func pastAccountsListing() throws {
        let container = try makeContainer()
        _ = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        // An in-progress account with no completion does not appear in Past Accounts.
        let period = try AccountingCalendarEngine.period(containing: date("2027-01-15"), accountingDay: 1)
        #expect(try AccountHistoryStore.pastAccountOverviews(in: container.mainContext).isEmpty)
        _ = try MonthlyAccountStore.begin(period: period, in: container.mainContext)
        #expect(try AccountHistoryStore.pastAccountOverviews(in: container.mainContext).isEmpty)

        let snapshot = try completedJanuaryAccount(container)
        let overviews = try AccountHistoryStore.pastAccountOverviews(in: container.mainContext)
        #expect(overviews.count == 1)
        #expect(overviews[0].latestSnapshotID == snapshot.id)
        #expect(overviews[0].periodLabel == "1 Jan – 31 Jan")
    }

    @MainActor
    @Test("AC-025: reopening creates a separate working amendment seeded from the snapshot; repeats never duplicate")
    func reopenCreatesSingleWorkingAmendment() throws {
        let container = try makeContainer()
        _ = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        let snapshot = try completedJanuaryAccount(container)
        let context = container.mainContext

        let amendment = try AccountHistoryStore.reopen(snapshotID: snapshot.id, in: context)
        #expect(amendment.id != snapshot.sourceWorkingAccountID)
        #expect(amendment.versionNumber == 2)
        #expect(amendment.parentSnapshotID == snapshot.id)
        #expect(amendment.statusRawValue == "inProgress")

        // Seeded with the recorded answers, editable from there.
        let entries = try MonthlyAccountStore.walkthroughEntries(for: amendment.id, sort: .alphabetical, in: context)
        #expect(entries.count == 1)
        #expect(entries[0].answer == .kept)

        // Repeated reopen/resume returns the same working amendment.
        let again = try AccountHistoryStore.reopen(snapshotID: snapshot.id, in: context)
        #expect(again.id == amendment.id)
        let inProgress = try context.fetch(FetchDescriptor<WorkingAccountRecord>(
            predicate: #Predicate { $0.statusRawValue == "inProgress" }
        ))
        #expect(inProgress.count == 1)

        // The completed version is untouched and still authoritative in Past Accounts.
        let overviews = try AccountHistoryStore.pastAccountOverviews(in: context)
        #expect(overviews.count == 1)
        #expect(overviews[0].latestSnapshotID == snapshot.id)
        #expect(overviews[0].amendmentInProgressAccountID == amendment.id)
        #expect(overviews[0].amendmentInProgressVersion == 2)
    }

    @MainActor
    @Test("AC-025/AC-026: completing an amendment creates exactly one new version with field-level events")
    func amendmentCompletionCreatesVersionAndEvents() throws {
        let container = try makeContainer()
        _ = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        _ = try onceOff(container, name: "Zebra", due: "2027-01-20")
        let snapshotV1 = try completedJanuaryAccount(container)
        let context = container.mainContext

        let amendment = try AccountHistoryStore.reopen(snapshotID: snapshotV1.id, in: context)
        let entries = try MonthlyAccountStore.walkthroughEntries(for: amendment.id, sort: .alphabetical, in: context)
        let zebra = try #require(entries.first { $0.name == "Zebra" })
        try MonthlyAccountStore.recordAnswer(
            entryID: zebra.id, answer: .partlyKept, note: "Paid half", in: context
        )

        let completionTime = Date(timeIntervalSince1970: 1_800_100_000)
        let snapshotV2 = try AccountHistoryStore.complete(
            accountID: amendment.id, in: context, now: completionTime
        )
        #expect(snapshotV2.versionNumber == 2)
        #expect(snapshotV2.parentSnapshotID == snapshotV1.id)
        #expect(snapshotV2.completedAt == completionTime)

        // Exactly one new version; the lineage has two completed versions.
        let versions = try AccountHistoryStore.completedVersions(
            lineageKey: snapshotV1.periodLineageKey, in: context
        )
        #expect(versions.map(\.versionNumber) == [2, 1])

        // Field-level event: answer change with before/after, note change with explicit absence.
        let events = try AccountHistoryStore.amendmentEvents(
            lineageKey: snapshotV1.periodLineageKey, in: context
        )
        #expect(events.count == 1)
        let event = try #require(events.first)
        #expect(event.fromSnapshotID == snapshotV1.id)
        #expect(event.toSnapshotID == snapshotV2.id)
        #expect(event.workingAccountID == amendment.id)
        #expect(event.occurredAt == completionTime)
        let changes = try AccountHistoryEngine.decodeFieldChanges(event.fieldChangesJSON)
        #expect(changes.count == 2)
        let answerChange = try #require(changes.first { $0.fieldLabel == "Answer" })
        #expect(answerChange.commitmentName == "Zebra")
        #expect(answerChange.before == "Not kept")
        #expect(answerChange.after == "Partly kept")
        let noteChange = try #require(changes.first { $0.fieldLabel == "Note" })
        #expect(noteChange.commitmentName == "Zebra")
        #expect(noteChange.before == nil)
        #expect(noteChange.after == "Paid half")

        // Version 1 remains inspectable and unchanged; version 2 is authoritative.
        let v1Entries = try AccountHistoryStore.snapshotEntries(snapshotID: snapshotV1.id, in: context)
        #expect(v1Entries.first { $0.commitmentName == "Zebra" }?.answerRawValue == "notKept")
        let v2Entries = try AccountHistoryStore.snapshotEntries(snapshotID: snapshotV2.id, in: context)
        #expect(v2Entries.first { $0.commitmentName == "Zebra" }?.answerRawValue == "partlyKept")
        let overviews = try AccountHistoryStore.pastAccountOverviews(in: context)
        #expect(overviews[0].latestSnapshotID == snapshotV2.id)
        #expect(overviews[0].amendmentInProgressAccountID == nil)

        // A repeated completion of the same amendment does not duplicate the version.
        let retry = try AccountHistoryStore.complete(accountID: amendment.id, in: context)
        #expect(retry.id == snapshotV2.id)
        #expect(try AccountHistoryStore.completedVersions(
            lineageKey: snapshotV1.periodLineageKey, in: context
        ).count == 2)
    }

    @MainActor
    @Test("Only the latest completed version may be amended; reopening an older one is refused")
    func reopenOlderVersionIsRefused() throws {
        let container = try makeContainer()
        _ = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        _ = try onceOff(container, name: "Zebra", due: "2027-01-20")
        let snapshotV1 = try completedJanuaryAccount(container)
        let context = container.mainContext

        // Complete a second version so version 1 is no longer the latest. (Reopen seeds
        // every answer from the snapshot, so the amendment is immediately completable.)
        let amendment = try AccountHistoryStore.reopen(snapshotID: snapshotV1.id, in: context)
        let snapshotV2 = try AccountHistoryStore.complete(accountID: amendment.id, in: context)
        #expect(snapshotV2.versionNumber == 2)

        // Reopening the older version is refused by the store and forks no new version.
        #expect(throws: AccountHistoryStoreError.notLatestCompletedVersion(latestVersion: 2)) {
            try AccountHistoryStore.reopen(snapshotID: snapshotV1.id, in: context)
        }
        #expect(try context.fetch(FetchDescriptor<WorkingAccountRecord>(
            predicate: #Predicate { $0.statusRawValue == "inProgress" }
        )).isEmpty)
        #expect(try AccountHistoryStore.completedVersions(
            lineageKey: snapshotV1.periodLineageKey, in: context
        ).count == 2)

        // The latest version still amends normally.
        let next = try AccountHistoryStore.reopen(snapshotID: snapshotV2.id, in: context)
        #expect(next.versionNumber == 3)
        #expect(next.parentSnapshotID == snapshotV2.id)
    }

    @MainActor
    @Test("Amendment entries show the parent snapshot's frozen details, not later source edits")
    func amendmentEntriesUseFrozenSnapshotDetails() throws {
        let container = try makeContainer()
        let aardvark = try onceOff(container, name: "Aardvark", due: "2027-01-10", amount: "100")
        let snapshot = try completedJanuaryAccount(container)
        let context = container.mainContext

        // Edit the source commitment after completion: name, amount and due date change.
        let category = try category(container)
        var draft = CommitmentDraft()
        draft.name = "Aardvark renamed"
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2027-01-12")
        draft.amountText = "999"
        draft.currencyCode = "ZAR"
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        try CommitmentManagement.updateCommitment(id: aardvark.id, with: validated, in: context)

        let amendment = try AccountHistoryStore.reopen(snapshotID: snapshot.id, in: context)
        let entries = try MonthlyAccountStore.walkthroughEntries(for: amendment.id, sort: .alphabetical, in: context)
        let entry = try #require(entries.first)
        // Everything displayed comes from the frozen snapshot, not the edited source.
        #expect(entry.name == "Aardvark")
        #expect(entry.amountCanonical == "100")
        #expect(entry.dueDate?.iso8601 == "2027-01-10")
        #expect(entry.eligibleOccurrenceDates.map(\.iso8601) == ["2027-01-10"])
        #expect(entry.answer == .kept)
        #expect(!entry.isEnded)
    }

    @MainActor
    @Test("An amendment stays reviewable after a source commitment is deleted (frozen fallback)")
    func amendmentFallbackForDeletedSource() throws {
        let container = try makeContainer()
        let aardvark = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        let snapshot = try completedJanuaryAccount(container)
        let context = container.mainContext

        try AccountPersistenceOperations.deleteCommitment(id: aardvark.id, in: context)
        let amendment = try AccountHistoryStore.reopen(snapshotID: snapshot.id, in: context)

        let entries = try MonthlyAccountStore.walkthroughEntries(for: amendment.id, sort: .alphabetical, in: context)
        #expect(entries.count == 1)
        #expect(entries[0].name == "Aardvark")
        #expect(entries[0].answer == .kept)
        // The ended badge is frozen at completion: the commitment was active then, and
        // deleting it afterwards changes nothing the amendment displays.
        #expect(!entries[0].isEnded)
    }

    @MainActor
    @Test("reopen refuses an in-progress amendment parented to a different snapshot")
    func reopenRejectsInconsistentAmendmentParent() throws {
        let container = try makeContainer()
        _ = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        let snapshotV1 = try completedJanuaryAccount(container)
        let context = container.mainContext

        // An amendment parented to version 1 is in progress...
        let amendment = try AccountHistoryStore.reopen(snapshotID: snapshotV1.id, in: context)
        #expect(amendment.versionNumber == 2)

        // ...and a newer completed version exists (seeded directly, the state a failed
        // historical write could leave behind).
        let snapshotV2 = CompletedAccountSnapshotRecord(
            calendarIdentity: "primary",
            periodStartDateISO: "2027-01-01",
            periodEndDateISO: "2027-01-31",
            versionNumber: 2,
            completedAt: Date(timeIntervalSince1970: 1_800_200_000),
            sourceWorkingAccountID: UUID()
        )
        context.insert(snapshotV2)
        try context.save()

        // Reopening the latest version must NOT resume the v1-parented amendment: its
        // changes belong to version 1, so the store refuses instead of misattributing.
        #expect(throws: AccountHistoryStoreError.inconsistentAmendmentInProgress(
            amendmentVersion: 2,
            parentVersion: 2
        )) {
            try AccountHistoryStore.reopen(snapshotID: snapshotV2.id, in: context)
        }
        // Nothing is created or mutated: the v1 amendment stays the only in-progress one.
        let inProgress = try context.fetch(FetchDescriptor<WorkingAccountRecord>(
            predicate: #Predicate { $0.statusRawValue == "inProgress" }
        ))
        #expect(inProgress.count == 1)
        #expect(inProgress.first?.id == amendment.id)
    }

    @MainActor
    @Test("The ended state shown in an amendment is frozen at completion")
    func amendmentEntriesFreezeEndedStateAtCompletion() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let period = try AccountingCalendarEngine.period(containing: date("2027-01-15"), accountingDay: 1)

        // Aardvark is active at completion and ended afterwards: the amendment must not
        // pick the ending up.
        let active = try onceOff(container, name: "Aardvark", due: "2027-01-10")

        // Zebra is ended mid-period before completion: that ending is part of the record.
        let category = try category(container)
        var draft = CommitmentDraft()
        draft.name = "Zebra"
        draft.categoryID = category.id
        draft.kind = .recurring
        draft.recurringActivationDate = try date("2027-01-01")
        draft.recurringFirstDueDate = try date("2027-01-01")
        draft.recurringFrequency = .weekly
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let endedEarly = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)

        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        try CommitmentManagement.endCommitment(
            id: endedEarly.id, effectiveEndDate: date("2027-01-15"), in: context
        )
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(entries.count == 2)
        for entry in entries {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        let snapshot = try AccountHistoryStore.complete(accountID: account.id, in: context)

        // End the other commitment AFTER completion.
        try CommitmentManagement.endCommitment(
            id: active.id, effectiveEndDate: date("2027-01-10"), in: context
        )

        let amendment = try AccountHistoryStore.reopen(snapshotID: snapshot.id, in: context)
        let amendmentEntries = try MonthlyAccountStore.walkthroughEntries(
            for: amendment.id, sort: .alphabetical, in: context
        )
        let aardvark = try #require(amendmentEntries.first { $0.name == "Aardvark" })
        let zebra = try #require(amendmentEntries.first { $0.name == "Zebra" })
        #expect(!aardvark.isEnded) // frozen: active at completion, ended afterwards
        #expect(zebra.isEnded)     // frozen: already ended at completion
    }

    @MainActor
    @Test("Past Accounts lists only lineages with completed versions, newest period first")
    func pastAccountsListing() throws {
        let container = try makeContainer()
        _ = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        // An in-progress account with no completion does not appear in Past Accounts.
        let period = try AccountingCalendarEngine.period(containing: date("2027-01-15"), accountingDay: 1)
        #expect(try AccountHistoryStore.pastAccountOverviews(in: container.mainContext).isEmpty)
        _ = try MonthlyAccountStore.begin(period: period, in: container.mainContext)
        #expect(try AccountHistoryStore.pastAccountOverviews(in: container.mainContext).isEmpty)

        let snapshot = try completedJanuaryAccount(container)
        let overviews = try AccountHistoryStore.pastAccountOverviews(in: container.mainContext)
        #expect(overviews.count == 1)
        #expect(overviews[0].latestSnapshotID == snapshot.id)
        #expect(overviews[0].periodLabel == "1 Jan – 31 Jan")
    }

    @MainActor
    @Test("AC-025: an unfinished amendment resumes with its saved answer and note in a fresh context")
    func amendmentResumesAfterContextRecreation() throws {
        let container = try makeContainer()
        _ = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        _ = try onceOff(container, name: "Zebra", due: "2027-01-20")
        let snapshot = try completedJanuaryAccount(container)
        try container.mainContext.save()

        let firstSession = ModelContext(container)
        let amendment = try AccountHistoryStore.reopen(snapshotID: snapshot.id, in: firstSession)
        let entries = try MonthlyAccountStore.walkthroughEntries(
            for: amendment.id, sort: .alphabetical, in: firstSession
        )
        let zebra = try #require(entries.first { $0.name == "Zebra" })
        try MonthlyAccountStore.recordAnswer(
            entryID: zebra.id, answer: .partlyKept, note: "Saved before leaving", in: firstSession
        )
        try firstSession.save()

        let resumedSession = ModelContext(container)
        let resumed = try AccountHistoryStore.reopen(snapshotID: snapshot.id, in: resumedSession)
        #expect(resumed.id == amendment.id)
        let resumedEntries = try MonthlyAccountStore.walkthroughEntries(
            for: resumed.id, sort: .alphabetical, in: resumedSession
        )
        let resumedZebra = try #require(resumedEntries.first { $0.name == "Zebra" })
        #expect(resumedZebra.answer == .partlyKept)
        #expect(resumedZebra.note == "Saved before leaving")

        let overview = try #require(AccountHistoryStore.pastAccountOverviews(in: resumedSession).first)
        #expect(overview.latestSnapshotID == snapshot.id)
        #expect(overview.latestVersionNumber == 1)
        #expect(overview.amendmentInProgressAccountID == amendment.id)
        #expect(overview.amendmentInProgressVersion == 2)
        #expect(try AccountHistoryStore.completedVersions(
            lineageKey: snapshot.periodLineageKey, in: resumedSession
        ).map(\.id) == [snapshot.id])

        // Finish the resumed amendment in the recreated context. This closes the
        // AC-025 lifecycle: resume, preserve the saved answer/note, and commit V2.
        let completionTime = Date(timeIntervalSince1970: 1_800_300_000)
        let snapshotV2 = try AccountHistoryStore.complete(
            accountID: resumed.id, in: resumedSession, now: completionTime
        )
        #expect(snapshotV2.versionNumber == 2)
        #expect(snapshotV2.parentSnapshotID == snapshot.id)
        #expect(snapshotV2.completedAt == completionTime)

        let versions = try AccountHistoryStore.completedVersions(
            lineageKey: snapshot.periodLineageKey, in: resumedSession
        )
        #expect(versions.map(\.versionNumber) == [2, 1])
        let originalEntries = try AccountHistoryStore.snapshotEntries(
            snapshotID: snapshot.id, in: resumedSession
        )
        #expect(originalEntries.first { $0.commitmentName == "Zebra" }?.answerRawValue == "notKept")
        let amendedEntries = try AccountHistoryStore.snapshotEntries(
            snapshotID: snapshotV2.id, in: resumedSession
        )
        #expect(amendedEntries.first { $0.commitmentName == "Zebra" }?.answerRawValue == "partlyKept")
        #expect(amendedEntries.first { $0.commitmentName == "Zebra" }?.note == "Saved before leaving")

        let events = try AccountHistoryStore.amendmentEvents(
            lineageKey: snapshot.periodLineageKey, in: resumedSession
        )
        #expect(events.count == 1)
        let event = try #require(events.first)
        #expect(event.fromSnapshotID == snapshot.id)
        #expect(event.toSnapshotID == snapshotV2.id)
        let changes = try AccountHistoryEngine.decodeFieldChanges(event.fieldChangesJSON)
        #expect(changes.contains { $0.fieldLabel == "Answer" && $0.before == "Not kept" && $0.after == "Partly kept" })
        #expect(changes.contains { $0.fieldLabel == "Note" && $0.before == nil && $0.after == "Saved before leaving" })

        let completedOverview = try #require(AccountHistoryStore.pastAccountOverviews(in: resumedSession).first)
        #expect(completedOverview.latestSnapshotID == snapshotV2.id)
        #expect(completedOverview.latestVersionNumber == 2)
        #expect(completedOverview.amendmentInProgressAccountID == nil)
    }

    @MainActor
    @Test("AC-026: completion retry from a fresh context returns the committed snapshot without duplication")
    func completionRetryAfterContextRecreationIsIdempotent() throws {
        let container = try makeContainer()
        _ = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        let snapshot = try completedJanuaryAccount(container)
        try container.mainContext.save()

        let relaunchedSession = ModelContext(container)
        let retry = try AccountHistoryStore.complete(
            accountID: snapshot.sourceWorkingAccountID, in: relaunchedSession
        )
        #expect(retry.id == snapshot.id)
        #expect(try relaunchedSession.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>()).count == 1)
        #expect(try relaunchedSession.fetch(FetchDescriptor<AmendmentEventRecord>()).isEmpty)
    }

}
