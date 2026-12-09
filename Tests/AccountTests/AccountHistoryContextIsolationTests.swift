import Foundation
import SwiftData
import Testing
@testable import Account

struct AccountHistoryContextIsolationTests {
    @MainActor
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    @MainActor
    private func createCommitment(in context: ModelContext) throws -> CommitmentRecord {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let category = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var draft = CommitmentDraft()
        draft.name = "Rent"
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try CivilDate(iso8601: "2027-01-10")
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        return try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
    }

    @MainActor
    private func createCompletedSnapshot(in context: ModelContext) throws -> CompletedAccountSnapshotRecord {
        let period = try AccountingCalendarEngine.period(
            containing: CivilDate(iso8601: "2027-01-15"),
            accountingDay: 1
        )
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(
            for: account.id,
            sort: .alphabetical,
            in: context
        )
        for entry in entries {
            try MonthlyAccountStore.recordAnswer(
                entryID: entry.id,
                answer: .kept,
                note: nil,
                in: context
            )
        }
        // Completion now requires a clean context; persist fixture setup first.
        try context.save()
        return try AccountHistoryStore.complete(accountID: account.id, in: context)
    }

    @MainActor
    @Test("AC-026 completion refuses unrelated pending edits without saving or discarding them")
    func completionDoesNotCommitOrDiscardUnrelatedChanges() throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        let commitment = try createCommitment(in: context)
        let period = try AccountingCalendarEngine.period(
            containing: CivilDate(iso8601: "2027-01-15"),
            accountingDay: 1
        )
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(
            for: account.id,
            sort: .alphabetical,
            in: context
        )
        for entry in entries {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        try context.save()

        commitment.name = "Unsaved unrelated edit"
        #expect(context.hasChanges)

        #expect(throws: AccountHistoryStoreError.unsavedChangesMustBeSaved) {
            try AccountHistoryStore.complete(accountID: account.id, in: context)
        }

        // The caller's edit remains in memory, but a separate context sees only
        // the last explicitly saved value.
        #expect(commitment.name == "Unsaved unrelated edit")
        #expect(context.hasChanges)
        let observer = ModelContext(container)
        let persisted = try #require(observer.fetch(FetchDescriptor<CommitmentRecord>()).first)
        #expect(persisted.name == "Rent")
        #expect(try observer.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>()).isEmpty)
    }

    @MainActor
    @Test("AC-025 reopen refuses unrelated pending edits without saving or discarding them")
    func reopenDoesNotCommitOrDiscardUnrelatedChanges() throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        let commitment = try createCommitment(in: context)
        let snapshot = try createCompletedSnapshot(in: context)
        try context.save()

        commitment.name = "Unsaved unrelated edit"
        #expect(context.hasChanges)

        #expect(throws: AccountHistoryStoreError.unsavedChangesMustBeSaved) {
            try AccountHistoryStore.reopen(snapshotID: snapshot.id, in: context)
        }

        #expect(commitment.name == "Unsaved unrelated edit")
        #expect(context.hasChanges)
        let observer = ModelContext(container)
        let persisted = try #require(observer.fetch(FetchDescriptor<CommitmentRecord>()).first)
        #expect(persisted.name == "Rent")
        #expect(try observer.fetch(FetchDescriptor<WorkingAccountRecord>()).filter {
            $0.parentSnapshotID == snapshot.id
        }.isEmpty)
    }
}

