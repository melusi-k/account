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
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    // MARK: Uniqueness integrity

    // The contract's unique constraints (2.6 one in-progress version per lineage,
    // 2.7 one entry per commitment per account) are domain invariants. SwiftData's
    // @Attribute(.unique) does not throw on save for a duplicated key on this
    // platform: an insert whose unique key already exists collapses into the stored
    // record instead, so a duplicate version key can never persist. Enforcement of
    // the remaining corrupt states sits in the store: startOrResumeWorkingAccount
    // refuses a lineage holding two in-progress records, dedupes its eligible
    // input, and reconcileEntries works in sets. These tests pin that enforcement.

    @MainActor
    @Test("AC-035 two in-progress versions of one lineage can never share a version key")
    func duplicateVersionKeyNeverPersists() throws {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        // Two records built with an identical version key. Save collapses the
        // duplicate key instead of throwing, so the lineage holds one record.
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
        try context.save()

        let stored = try context.fetch(FetchDescriptor<WorkingAccountRecord>())
        #expect(stored.count == 1)
        let surviving = try #require(stored.first)
        #expect(surviving.versionKey == "primary|2026-11-01|2026-11-30|v1")
        #expect(surviving.statusRawValue == "inProgress")

        // Resuming the lineage returns that one account; no second version is
        // created alongside it.
        let resumed = try #require(
            try AccountPersistenceOperations.startOrResumeWorkingAccount(
                periodStartDate: CivilDate(iso8601: "2026-11-01"),
                periodEndDate: CivilDate(iso8601: "2026-11-30"),
                eligibleCommitmentIDs: [UUID()],
                in: context
            )
        )
        #expect(resumed.id == surviving.id)
        #expect(resumed.versionNumber == 1)
        #expect(try context.fetch(FetchDescriptor<WorkingAccountRecord>()).count == 1)
    }

    @MainActor
    @Test("One commitment receives at most one entry in a working account")
    func duplicateEntryIsNeverWritten() throws {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        let commitmentID = UUID()

        // Duplicate ids in the eligible input collapse to one entry.
        let account = try #require(
            try AccountPersistenceOperations.startOrResumeWorkingAccount(
                periodStartDate: CivilDate(iso8601: "2026-11-01"),
                periodEndDate: CivilDate(iso8601: "2026-11-30"),
                eligibleCommitmentIDs: [commitmentID, commitmentID, commitmentID],
                in: context
            )
        )
        let accountID = account.id
        #expect(try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>(
            predicate: #Predicate { $0.workingAccountID == accountID }
        )).count == 1)

        // Reconciling the same set again still writes no second entry.
        try AccountPersistenceOperations.reconcileEntries(
            for: account,
            eligibleCommitmentIDs: [commitmentID],
            in: context
        )
        #expect(try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>(
            predicate: #Predicate { $0.workingAccountID == accountID }
        )).count == 1)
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
                for: Schema(versionedSchema: AccountCurrentSchema.self),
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
                for: Schema(versionedSchema: AccountCurrentSchema.self),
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
                for: Schema(versionedSchema: AccountCurrentSchema.self),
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
                for: Schema(versionedSchema: AccountCurrentSchema.self),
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
                for: Schema(versionedSchema: AccountCurrentSchema.self),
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

    @MainActor
    @Test("AC-022 AC-047 a multi-entry unfinished account recovers confirmed answers and rejects an interrupted next answer")
    func multiEntryAccountRecoversConfirmedProgressOnly() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")

        let accountID = UUID()
        let firstEntryID = UUID()
        let secondEntryID = UUID()

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            context.autosaveEnabled = false
            context.insert(WorkingAccountRecord(
                id: accountID,
                periodStartDateISO: "2026-10-01",
                periodEndDateISO: "2026-10-31",
                statusRawValue: "inProgress"
            ))
            context.insert(WorkingAccountEntryRecord(
                id: firstEntryID,
                workingAccountID: accountID,
                commitmentID: UUID()
            ))
            context.insert(WorkingAccountEntryRecord(
                id: secondEntryID,
                workingAccountID: accountID,
                commitmentID: UUID()
            ))
            try context.save()

            // The first answer is explicitly committed and must survive relaunch.
            try AccountPersistenceOperations.saveAnswer(
                entryID: firstEntryID,
                answer: .kept,
                note: "Confirmed first item",
                in: context
            )

            // The second answer is only an in-memory edit; no save is acknowledged.
            let second = try #require(context.fetch(
                FetchDescriptor<WorkingAccountEntryRecord>(
                    predicate: #Predicate { $0.id == secondEntryID }
                )
            ).first)
            second.answerRawValue = AccountAnswer.notKept.rawValue
            second.note = "Interrupted before confirmation"
        }

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            let account = try #require(context.fetch(
                FetchDescriptor<WorkingAccountRecord>(
                    predicate: #Predicate { $0.id == accountID }
                )
            ).first)
            let first = try #require(context.fetch(
                FetchDescriptor<WorkingAccountEntryRecord>(
                    predicate: #Predicate { $0.id == firstEntryID }
                )
            ).first)
            let second = try #require(context.fetch(
                FetchDescriptor<WorkingAccountEntryRecord>(
                    predicate: #Predicate { $0.id == secondEntryID }
                )
            ).first)

            #expect(account.statusRawValue == "inProgress")
            #expect(first.answerRawValue == AccountAnswer.kept.rawValue)
            #expect(first.note == "Confirmed first item")
            #expect(second.answerRawValue == nil)
            #expect(second.note == nil)
        }
    }

    @MainActor
    @Test("AC-022 kept, not-kept and partly-kept answers, with and without notes, all survive relaunch exactly")
    func fileStoreRelaunchPreservesEveryAnswerAndNoteCombination() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")

        let workingID = UUID()
        let keptWithNote = UUID()
        let keptNoNote = UUID()
        let notKeptWithNote = UUID()
        let notKeptNoNote = UUID()
        let partlyKeptWithNote = UUID()
        let partlyKeptNoNote = UUID()
        let entryIDs = [
            keptWithNote, keptNoNote,
            notKeptWithNote, notKeptNoNote,
            partlyKeptWithNote, partlyKeptNoNote
        ]

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            context.insert(WorkingAccountRecord(
                id: workingID,
                periodStartDateISO: "2026-10-01",
                periodEndDateISO: "2026-10-31"
            ))
            for entryID in entryIDs {
                context.insert(WorkingAccountEntryRecord(
                    id: entryID,
                    workingAccountID: workingID,
                    commitmentID: UUID()
                ))
            }
            try context.save()
            try AccountPersistenceOperations.saveAnswer(
                entryID: keptWithNote, answer: .kept, note: "Paid early", in: context
            )
            try AccountPersistenceOperations.saveAnswer(
                entryID: keptNoNote, answer: .kept, note: nil, in: context
            )
            try AccountPersistenceOperations.saveAnswer(
                entryID: notKeptWithNote, answer: .notKept, note: "Skipped, called them", in: context
            )
            try AccountPersistenceOperations.saveAnswer(
                entryID: notKeptNoNote, answer: .notKept, note: nil, in: context
            )
            try AccountPersistenceOperations.saveAnswer(
                entryID: partlyKeptWithNote, answer: .partlyKept, note: "Half the amount", in: context
            )
            try AccountPersistenceOperations.saveAnswer(
                entryID: partlyKeptNoNote, answer: .partlyKept, note: nil, in: context
            )
            try context.save()
        }

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            let stored = try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
            #expect(stored.count == 6)
            let byID = Dictionary(uniqueKeysWithValues: stored.map { ($0.id, $0) })

            #expect(byID[keptWithNote]?.answerRawValue == AccountAnswer.kept.rawValue)
            #expect(byID[keptWithNote]?.note == "Paid early")
            #expect(byID[keptNoNote]?.answerRawValue == AccountAnswer.kept.rawValue)
            #expect(byID[keptNoNote]?.note == nil)
            #expect(byID[notKeptWithNote]?.answerRawValue == AccountAnswer.notKept.rawValue)
            #expect(byID[notKeptWithNote]?.note == "Skipped, called them")
            #expect(byID[notKeptNoNote]?.answerRawValue == AccountAnswer.notKept.rawValue)
            #expect(byID[notKeptNoNote]?.note == nil)
            #expect(byID[partlyKeptWithNote]?.answerRawValue == AccountAnswer.partlyKept.rawValue)
            #expect(byID[partlyKeptWithNote]?.note == "Half the amount")
            #expect(byID[partlyKeptNoNote]?.answerRawValue == AccountAnswer.partlyKept.rawValue)
            #expect(byID[partlyKeptNoNote]?.note == nil)
        }
    }

}

