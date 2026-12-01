import Foundation
import SwiftData
import Testing
@testable import Account

/// BL-01 failure-recovery, rollback and integrity coverage.
/// Adds to the persistence tests in AccountAppTests without replacing them.
struct PersistenceIntegrityTests {
    @MainActor
    private func makeInMemoryContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV1.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    // MARK: Uniqueness integrity

    @MainActor
    @Test("AC-035 duplicate working-account version keys are rejected by the store")
    func duplicateVersionKeyIsRejected() throws {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        context.insert(WorkingAccountRecord(
            periodStartDateISO: "2026-11-01",
            periodEndDateISO: "2026-11-30",
            versionNumber: 1
        ))
        context.insert(WorkingAccountRecord(
            periodStartDateISO: "2026-11-01",
            periodEndDateISO: "2026-11-30",
            versionNumber: 1
        ))
        #expect(throws: (any Error).self) {
            try context.save()
        }
    }

    @MainActor
    @Test("One commitment receives at most one entry in a working account")
    func duplicateEntryKeyIsRejected() throws {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        let workingID = UUID()
        let commitmentID = UUID()
        context.insert(WorkingAccountRecord(
            id: workingID,
            periodStartDateISO: "2026-11-01",
            periodEndDateISO: "2026-11-30"
        ))
        context.insert(WorkingAccountEntryRecord(
            workingAccountID: workingID,
            commitmentID: commitmentID
        ))
        context.insert(WorkingAccountEntryRecord(
            workingAccountID: workingID,
            commitmentID: commitmentID
        ))
        #expect(throws: (any Error).self) {
            try context.save()
        }
    }

    // MARK: Failed operations leave the store unchanged

    @MainActor
    @Test("A rejected pause replacement leaves the stored pauses untouched")
    func rejectedPauseReplacementLeavesPausesUntouched() throws {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        let commitmentID = UUID()
        context.insert(CommitmentRecord(
            id: commitmentID,
            name: "Rates",
            categoryID: UUID(),
            kindRawValue: CommitmentKind.onceOff.rawValue,
            dueDateISO: "2026-11-15"
        ))
        context.insert(CommitmentPauseIntervalRecord(
            commitmentID: commitmentID,
            startDateISO: "2026-11-10",
            endDateISO: "2026-11-12"
        ))
        try context.save()

        let replacement = try PauseIntervalValue(
            startDate: CivilDate(iso8601: "2026-11-20"),
            endDate: CivilDate(iso8601: "2026-11-25")
        )
        #expect(throws: PersistenceOperationError.pauseRequiresRecurringCommitment) {
            try AccountPersistenceOperations.replacePauseIntervals(
                for: commitmentID,
                with: [replacement],
                in: context
            )
        }

        let pauses = try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>())
        #expect(pauses.count == 1)
        #expect(pauses.first?.startDateISO == "2026-11-10")
        #expect(pauses.first?.endDateISO == "2026-11-12")
    }

    @MainActor
    @Test("Deleting a missing commitment changes nothing")
    func deletingMissingCommitmentChangesNothing() throws {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        let categoryID = UUID()
        let commitmentID = UUID()
        context.insert(CategoryRecord(id: categoryID, kindRawValue: "starter", canonicalKey: "car", name: "Car"))
        context.insert(CommitmentRecord(
            id: commitmentID,
            name: "Insurance",
            categoryID: categoryID,
            kindRawValue: CommitmentKind.onceOff.rawValue,
            dueDateISO: "2026-11-15"
        ))
        try context.save()

        #expect(throws: PersistenceOperationError.commitmentNotFound) {
            try AccountPersistenceOperations.deleteCommitment(id: UUID(), in: context)
        }
        #expect(try context.fetch(FetchDescriptor<CommitmentRecord>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<CategoryRecord>()).count == 1)
    }

    @MainActor
    @Test("Reconciling a completed working account is rejected without changing its entries")
    func reconcileCompletedAccountIsRejected() throws {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        let workingID = UUID()
        let commitmentID = UUID()
        context.insert(WorkingAccountRecord(
            id: workingID,
            periodStartDateISO: "2026-10-01",
            periodEndDateISO: "2026-10-31",
            statusRawValue: "completed"
        ))
        context.insert(WorkingAccountEntryRecord(
            workingAccountID: workingID,
            commitmentID: commitmentID,
            answerRawValue: AccountAnswer.kept.rawValue
        ))
        try context.save()

        let completed = try #require(
            context.fetch(FetchDescriptor<WorkingAccountRecord>()).first
        )
        #expect(throws: PersistenceOperationError.workingAccountNotInProgress) {
            try AccountPersistenceOperations.reconcileEntries(
                for: completed,
                eligibleCommitmentIDs: [UUID()],
                in: context
            )
        }
        let entries = try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
        #expect(entries.count == 1)
        #expect(entries.first?.commitmentID == commitmentID)
        #expect(entries.first?.answerRawValue == AccountAnswer.kept.rawValue)
    }

    @MainActor
    @Test("An inverted period range creates no working account")
    func invalidPeriodRangeCreatesNothing() throws {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        #expect(throws: PersistenceOperationError.invalidPeriodRange) {
            try AccountPersistenceOperations.startOrResumeWorkingAccount(
                periodStartDate: CivilDate(iso8601: "2026-12-01"),
                periodEndDate: CivilDate(iso8601: "2026-11-30"),
                eligibleCommitmentIDs: [UUID()],
                in: context
            )
        }
        #expect(try context.fetch(FetchDescriptor<WorkingAccountRecord>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>()).isEmpty)
    }

    @MainActor
    @Test("Two in-progress accounts for one period lineage fail closed")
    func duplicateInProgressAccountsFailClosed() throws {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        context.insert(WorkingAccountRecord(
            periodStartDateISO: "2026-11-01",
            periodEndDateISO: "2026-11-30",
            versionNumber: 1
        ))
        context.insert(WorkingAccountRecord(
            periodStartDateISO: "2026-11-01",
            periodEndDateISO: "2026-11-30",
            versionNumber: 2
        ))
        try context.save()

        #expect(throws: PersistenceOperationError.duplicateInProgressAccounts) {
            try AccountPersistenceOperations.startOrResumeWorkingAccount(
                periodStartDate: CivilDate(iso8601: "2026-11-01"),
                periodEndDate: CivilDate(iso8601: "2026-11-30"),
                eligibleCommitmentIDs: [UUID()],
                in: context
            )
        }
        #expect(try context.fetch(FetchDescriptor<WorkingAccountRecord>()).count == 2)
    }

    // MARK: Relaunch persistence and interrupted writes (file-backed store)

    @MainActor
    @Test("AC-022 AC-047 a confirmed answer survives relaunch; an unconfirmed change does not")
    func fileStoreRelaunchKeepsConfirmedWritesOnly() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")

        let workingID = UUID()
        let entryID = UUID()
        let commitmentID = UUID()

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountSchemaV1.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            context.insert(WorkingAccountRecord(
                id: workingID,
                periodStartDateISO: "2026-10-01",
                periodEndDateISO: "2026-10-31"
            ))
            context.insert(WorkingAccountEntryRecord(
                id: entryID,
                workingAccountID: workingID,
                commitmentID: commitmentID
            ))
            try context.save()
            try AccountPersistenceOperations.saveAnswer(
                entryID: entryID,
                answer: .kept,
                note: "Confirmed",
                in: context
            )
            try context.save()
        }

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountSchemaV1.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            context.autosaveEnabled = false
            let entry = try #require(
                context.fetch(FetchDescriptor<WorkingAccountEntryRecord>()).first
            )
            #expect(entry.answerRawValue == AccountAnswer.kept.rawValue)
            #expect(entry.note == "Confirmed")

            // An interrupted write: mutate but never confirm the save.
            entry.note = "Unconfirmed change"
        }

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountSchemaV1.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            let entry = try #require(
                context.fetch(FetchDescriptor<WorkingAccountEntryRecord>()).first
            )
            #expect(entry.answerRawValue == AccountAnswer.kept.rawValue)
            #expect(entry.note == "Confirmed")
        }
    }

    @MainActor
    @Test("AC-047 completed snapshots survive relaunch unchanged")
    func fileStoreRelaunchPreservesCompletedSnapshot() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")

        let snapshotID = UUID()
        let commitmentID = UUID()

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountSchemaV1.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            context.insert(CompletedAccountSnapshotRecord(
                id: snapshotID,
                periodStartDateISO: "2026-10-01",
                periodEndDateISO: "2026-10-31",
                versionNumber: 1,
                sourceWorkingAccountID: UUID()
            ))
            context.insert(CompletedAccountEntrySnapshotRecord(
                snapshotID: snapshotID,
                originalCommitmentID: commitmentID,
                commitmentName: "Rent",
                commitmentKindRawValue: CommitmentKind.onceOff.rawValue,
                categoryID: UUID(),
                categoryLabel: "Household",
                amountCanonical: "8500",
                currencyCode: "ZAR",
                answerRawValue: AccountAnswer.kept.rawValue,
                note: "Paid in full"
            ))
            try context.save()
        }

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountSchemaV1.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            let snapshot = try #require(
                context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>()).first
            )
            let entry = try #require(
                context.fetch(FetchDescriptor<CompletedAccountEntrySnapshotRecord>()).first
            )
            #expect(snapshot.versionNumber == 1)
            #expect(snapshot.periodLineageKey == "primary|2026-10-01|2026-10-31")
            #expect(entry.commitmentName == "Rent")
            #expect(entry.amountCanonical == "8500")
            #expect(entry.note == "Paid in full")
        }
    }
}
