import Foundation
import SwiftData
import Testing
@testable import Account

struct CommitmentManagementTests {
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
    private func seededCategory(_ container: ModelContainer, key: String = "household") throws -> CategoryRecord {
        let context = container.mainContext
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let category = try #require(
            context.fetch(FetchDescriptor<CategoryRecord>()).first(where: { $0.canonicalKey == key })
        )
        return category
    }

    @MainActor
    private func onceOffDraft(
        name: String = "Pay back Thabo",
        categoryID: UUID,
        due: String = "2026-12-15",
        amount: String = "",
        currency: String? = nil
    ) throws -> ValidatedCommitment {
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = categoryID
        draft.kind = .onceOff
        draft.onceOffDueDate = try date(due)
        draft.amountText = amount
        draft.currencyCode = currency
        return try #require(CommitmentDraftValidation.validated(draft))
    }

    @MainActor
    @Test("AC-005 the four starter categories seed once, deterministically")
    func starterCategoriesSeedOnce() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)

        let categories = try context.fetch(FetchDescriptor<CategoryRecord>())
        #expect(categories.count == 4)
        #expect(Set(categories.map(\.canonicalKey)) == Set(StarterCategories.order))
        for key in StarterCategories.order {
            let category = try #require(categories.first(where: { $0.canonicalKey == key }))
            #expect(category.id == StarterCategories.id(forKey: key))
        }
    }

    @MainActor
    @Test("Create persists every validated field")
    func createPersistsFields() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        var draft = CommitmentDraft()
        draft.name = "Rent"
        draft.categoryID = category.id
        draft.kind = .recurring
        draft.recurringActivationDate = try date("2027-01-01")
        draft.recurringFirstDueDate = try date("2027-01-31")
        draft.recurringFrequency = .monthly
        draft.amountText = "8500.50"
        draft.currencyCode = "ZAR"
        draft.note = "Monthly"
        let validated = try #require(CommitmentDraftValidation.validated(draft))

        let record = try CommitmentManagement.createCommitment(
            validated, accountingDay: 1, in: context
        )
        #expect(record.name == "Rent")
        #expect(record.dueDateISO == "2027-01-31")
        #expect(record.activationDateISO == "2027-01-01")
        #expect(record.recurrenceFrequencyRawValue == "monthly")
        #expect(record.recurrenceInterval == 1)
        #expect(record.recurrenceAnchorISO == "2027-01-31")
        #expect(record.recurrenceAnchorDay == 31)
        #expect(record.recurrenceAnchorMonth == 1)
        #expect(record.amountCanonical == "8500.5")
        #expect(record.currencyCode == "ZAR")
        #expect(record.note == "Monthly")
    }

    @MainActor
    @Test("AC-006 a once-off due date in a completed period is blocked; earlier unanswered and future periods are allowed")
    func dueDateInCompletedPeriodIsBlocked() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        // November 2026 (accounting day 1) is completed.
        context.insert(CompletedAccountSnapshotRecord(
            periodStartDateISO: "2026-11-01",
            periodEndDateISO: "2026-11-30",
            versionNumber: 1,
            sourceWorkingAccountID: UUID()
        ))
        try context.save()

        #expect(throws: CommitmentManagementError.dueDateInCompletedPeriod(
            periodStartISO: "2026-11-01",
            periodEndISO: "2026-11-30"
        )) {
            try CommitmentManagement.createCommitment(
                onceOffDraft(categoryID: category.id, due: "2026-11-15"),
                accountingDay: 1,
                in: context
            )
        }
        // The commitment is never moved into a later period: nothing was created.
        #expect(try context.fetch(FetchDescriptor<CommitmentRecord>()).isEmpty)

        // An earlier unanswered period and a future period both allow creation.
        // Distinct names keep AC-008's duplicate rule out of this AC-006 scenario.
        _ = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "October rates", categoryID: category.id, due: "2026-10-15"),
            accountingDay: 1,
            in: context
        )
        _ = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "March licence", categoryID: category.id, due: "2027-03-15"),
            accountingDay: 1,
            in: context
        )
        let records = try context.fetch(FetchDescriptor<CommitmentRecord>())
        #expect(records.count == 2)
        #expect(Set(records.map(\.dueDateISO)) == Set(["2026-10-15", "2027-03-15"]))
    }

    @MainActor
    @Test("AC-008 a possible duplicate warns; continuing creates a distinct record, cancelling creates none")
    func possibleDuplicateFlow() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        _ = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Car insurance", categoryID: category.id),
            accountingDay: 1,
            in: context
        )

        // Same name, different case: a possible duplicate.
        #expect(throws: CommitmentManagementError.possibleDuplicate(existingNames: ["Car insurance"])) {
            try CommitmentManagement.createCommitment(
                onceOffDraft(name: "car INSURANCE", categoryID: category.id),
                accountingDay: 1,
                in: context
            )
        }
        // Cancelling creates nothing.
        #expect(try context.fetch(FetchDescriptor<CommitmentRecord>()).count == 1)

        // Continuing creates a distinct record; no merge happens.
        let continued = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "car INSURANCE", categoryID: category.id),
            allowDuplicate: true,
            accountingDay: 1,
            in: context
        )
        let records = try context.fetch(FetchDescriptor<CommitmentRecord>())
        #expect(records.count == 2)
        #expect(Set(records.map(\.id)).count == 2)
        #expect(continued.name == "car INSURANCE")
    }

    @MainActor
    @Test("AC-010 editing name and amount keeps the unfinished account's answer and note")
    func editKeepsAnswersOnStillEligibleEntry() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        let record = try CommitmentManagement.createCommitment(
            onceOffDraft(categoryID: category.id, due: "2026-12-15"),
            accountingDay: 1,
            in: context
        )
        let working = try #require(
            try AccountPersistenceOperations.startOrResumeWorkingAccount(
                periodStartDate: date("2026-12-01"),
                periodEndDate: date("2026-12-31"),
                eligibleCommitmentIDs: [record.id],
                in: context
            )
        )
        let entry = try #require(
            context.fetch(FetchDescriptor<WorkingAccountEntryRecord>()).first
        )
        try AccountPersistenceOperations.saveAnswer(
            entryID: entry.id, answer: .partlyKept, note: "Half", in: context
        )

        var draft = CommitmentDraft()
        draft.name = "Pay back Thabo (updated)"
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2026-12-15")
        draft.amountText = "250"
        draft.currencyCode = "ZAR"
        try CommitmentManagement.updateCommitment(
            id: record.id,
            with: try #require(CommitmentDraftValidation.validated(draft)),
            in: context
        )

        let entries = try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
        #expect(entries.count == 1)
        #expect(entries.first?.workingAccountID == working.id)
        #expect(entries.first?.answerRawValue == AccountAnswer.partlyKept.rawValue)
        #expect(entries.first?.note == "Half")
    }

    @MainActor
    @Test("AC-010 AC-021a an edit that moves the due date out of the period removes the entry; moving it back adds an unanswered entry")
    func editChangingEligibilityReconcilesEntry() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        let record = try CommitmentManagement.createCommitment(
            onceOffDraft(categoryID: category.id, due: "2026-12-15"),
            accountingDay: 1,
            in: context
        )
        _ = try #require(
            try AccountPersistenceOperations.startOrResumeWorkingAccount(
                periodStartDate: date("2026-12-01"),
                periodEndDate: date("2026-12-31"),
                eligibleCommitmentIDs: [record.id],
                in: context
            )
        )

        // Move the due date to January: removed from the unfinished December account.
        var draft = CommitmentDraft()
        draft.name = "Pay back Thabo"
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2027-01-15")
        try CommitmentManagement.updateCommitment(
            id: record.id,
            with: try #require(CommitmentDraftValidation.validated(draft)),
            in: context
        )
        #expect(try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>()).isEmpty)

        // Move it back into December: it reappears as a new unanswered entry.
        draft.onceOffDueDate = try date("2026-12-20")
        try CommitmentManagement.updateCommitment(
            id: record.id,
            with: try #require(CommitmentDraftValidation.validated(draft)),
            in: context
        )
        let entries = try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
        #expect(entries.count == 1)
        #expect(entries.first?.answerRawValue == nil)
    }

    @MainActor
    @Test("AC-015 ending while paused closes the open pause at the end date and keeps earlier eligible occurrences")
    func endWhilePausedClosesOpenPause() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        var draft = CommitmentDraft()
        draft.name = "Gym"
        draft.categoryID = category.id
        draft.kind = .recurring
        draft.recurringActivationDate = try date("2027-01-01")
        draft.recurringFirstDueDate = try date("2027-01-05")
        draft.recurringFrequency = .weekly
        let record = try CommitmentManagement.createCommitment(
            try #require(CommitmentDraftValidation.validated(draft)),
            accountingDay: 1,
            in: context
        )
        try AccountPersistenceOperations.replacePauseIntervals(
            for: record.id,
            with: [try PauseIntervalValue(startDate: date("2027-01-12"))],
            in: context
        )

        try CommitmentManagement.endCommitment(
            id: record.id,
            effectiveEndDate: date("2027-01-20"),
            in: context
        )

        let pauses = try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>())
        #expect(pauses.count == 1)
        #expect(pauses.first?.startDateISO == "2027-01-12")
        #expect(pauses.first?.endDateISO == "2027-01-20")

        // Eligibility after ending: only 5 January survives (AC-015/AC-016).
        let fetchedRecord = try #require(
            context.fetch(FetchDescriptor<CommitmentRecord>()).first
        )
        let schedule = try #require(
            CommitmentManagement.scheduleValue(
                for: fetchedRecord,
                pauses: try CommitmentManagement.storedPauseValues(for: record.id, in: context)
            )
        )
        let dates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
            for: schedule,
            in: try AccountingPeriod(startDate: date("2027-01-01"), endDate: date("2027-01-31"))
        )
        #expect(dates.map(\.iso8601) == ["2027-01-05"])
    }

    @MainActor
    @Test("AC-016 an ended commitment stays in the unfinished period it was eligible for, and leaves future ones")
    func endedCommitmentReconcilesAcrossPeriods() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        var draft = CommitmentDraft()
        draft.name = "Gym"
        draft.categoryID = category.id
        draft.kind = .recurring
        draft.recurringActivationDate = try date("2027-01-01")
        draft.recurringFirstDueDate = try date("2027-01-05")
        draft.recurringFrequency = .weekly
        let record = try CommitmentManagement.createCommitment(
            try #require(CommitmentDraftValidation.validated(draft)),
            accountingDay: 1,
            in: context
        )

        // Unfinished accounts for January and February both contain the commitment.
        _ = try #require(
            try AccountPersistenceOperations.startOrResumeWorkingAccount(
                periodStartDate: date("2027-01-01"),
                periodEndDate: date("2027-01-31"),
                eligibleCommitmentIDs: [record.id],
                in: context
            )
        )
        _ = try #require(
            try AccountPersistenceOperations.startOrResumeWorkingAccount(
                periodStartDate: date("2027-02-01"),
                periodEndDate: date("2027-02-28"),
                eligibleCommitmentIDs: [record.id],
                in: context
            )
        )

        try CommitmentManagement.endCommitment(
            id: record.id,
            effectiveEndDate: date("2027-01-20"),
            in: context
        )

        let entries = try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
        #expect(entries.count == 1)
        let januaryAccount = try #require(
            context.fetch(FetchDescriptor<WorkingAccountRecord>())
                .first(where: { $0.periodStartDateISO == "2027-01-01" })
        )
        #expect(entries.first?.workingAccountID == januaryAccount.id)
    }

    @MainActor
    @Test("AC-011 a custom category is deleted only after active commitments are reassigned")
    func categoryReassignmentThenDeletion() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        let custom = try CommitmentManagement.createCustomCategory(name: "Subscriptions", in: context)
        _ = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Internet", categoryID: custom.id),
            accountingDay: 1,
            in: context
        )

        // Blocked while an active commitment references it.
        #expect(throws: PersistenceOperationError.categoryHasActiveCommitments) {
            try AccountPersistenceOperations.deleteCategory(id: custom.id, in: context)
        }

        let moved = try CommitmentManagement.reassignActiveCommitments(
            fromCategoryID: custom.id,
            toCategoryID: category.id,
            in: context
        )
        #expect(moved == 1)
        try AccountPersistenceOperations.deleteCategory(id: custom.id, in: context)

        let record = try #require(context.fetch(FetchDescriptor<CommitmentRecord>()).first)
        #expect(record.categoryID == category.id)
        #expect(try context.fetch(FetchDescriptor<CategoryRecord>())
            .contains(where: { $0.id == custom.id }) == false)
    }

    @MainActor
    @Test("Custom categories can be created and renamed; starter categories cannot be renamed")
    func categoryManagement() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        let custom = try CommitmentManagement.createCustomCategory(name: "Pets", in: context)
        try CommitmentManagement.renameCategory(id: custom.id, to: "Pet care", in: context)
        #expect(try context.fetch(FetchDescriptor<CategoryRecord>())
            .first(where: { $0.id == custom.id })?.name == "Pet care")

        #expect(throws: CommitmentManagementError.starterCategoryIsReadOnly) {
            try CommitmentManagement.renameCategory(id: category.id, to: "Home", in: context)
        }
        #expect(throws: CommitmentManagementError.invalidDraft) {
            try CommitmentManagement.createCustomCategory(name: "  ", in: context)
        }
    }

    @MainActor
    @Test("Changing a recurring commitment to once-off clears its recurrence and pause data")
    func kindChangeClearsRecurrenceData() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        var recurringDraft = CommitmentDraft()
        recurringDraft.name = "Gym"
        recurringDraft.categoryID = category.id
        recurringDraft.kind = .recurring
        recurringDraft.recurringActivationDate = try date("2027-01-01")
        recurringDraft.recurringFirstDueDate = try date("2027-01-05")
        recurringDraft.recurringFrequency = .weekly
        let record = try CommitmentManagement.createCommitment(
            try #require(CommitmentDraftValidation.validated(recurringDraft)),
            accountingDay: 1,
            in: context
        )
        try AccountPersistenceOperations.replacePauseIntervals(
            for: record.id,
            with: [try PauseIntervalValue(startDate: date("2027-01-12"), endDate: date("2027-01-19"))],
            in: context
        )

        var onceOff = CommitmentDraft()
        onceOff.name = "Gym"
        onceOff.categoryID = category.id
        onceOff.kind = .onceOff
        onceOff.onceOffDueDate = try date("2027-02-01")
        try CommitmentManagement.updateCommitment(
            id: record.id,
            with: try #require(CommitmentDraftValidation.validated(onceOff)),
            in: context
        )

        let updated = try #require(context.fetch(FetchDescriptor<CommitmentRecord>()).first)
        #expect(updated.kindRawValue == "onceOff")
        #expect(updated.dueDateISO == "2027-02-01")
        #expect(updated.recurrenceAnchorISO == nil)
        #expect(updated.activationDateISO == nil)
        #expect(try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>()).isEmpty)
    }

    @MainActor
    @Test("AC-006 a once-off due date in the current open period is accepted and eligible")
    func dueDateInCurrentOpenPeriodIsAccepted() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        let formatter = ISO8601DateFormatter()
        let createdAt = try #require(formatter.date(from: "2026-12-20T12:00:00Z"))
        let record = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "December rates", categoryID: category.id, due: "2026-12-15"),
            accountingDay: 1,
            in: context,
            now: createdAt
        )
        #expect(record.createdAt == createdAt)
        #expect(record.dueDateISO == "2026-12-15")
        #expect(record.effectiveEndDateISO == nil)

        let period = try AccountingPeriod(startDate: date("2026-12-01"), endDate: date("2026-12-31"))
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(entries.map(\.commitmentID) == [record.id])
    }

    @MainActor
    @Test("AC-008 a near-duplicate name warns; deliberately continuing creates a distinct record")
    func nearDuplicateWarnsButNeverBlocks() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        _ = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Car insurance", categoryID: category.id),
            accountingDay: 1,
            in: context
        )

        // One edit away (missing letter): a likely duplicate warns with the existing name.
        #expect(throws: CommitmentManagementError.possibleDuplicate(existingNames: ["Car insurance"])) {
            try CommitmentManagement.createCommitment(
                onceOffDraft(name: "Car insurnce", categoryID: category.id),
                accountingDay: 1,
                in: context
            )
        }
        // Cancelling creates nothing.
        #expect(try context.fetch(FetchDescriptor<CommitmentRecord>()).count == 1)

        // Deliberate continuation always creates a separate commitment; no merge happens.
        let continued = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Car insurnce", categoryID: category.id),
            allowDuplicate: true,
            accountingDay: 1,
            in: context
        )
        #expect(continued.name == "Car insurnce")
        let records = try context.fetch(FetchDescriptor<CommitmentRecord>())
        #expect(records.count == 2)
        #expect(Set(records.map(\.id)).count == 2)
    }

    @MainActor
    @Test("AC-008 whitespace, case and punctuation differences alone still warn")
    func normalizedExactDifferencesWarn() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        _ = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Gym Membership", categoryID: category.id),
            accountingDay: 1,
            in: context
        )

        // Doubled inner whitespace and case differences normalize to the same name.
        #expect(throws: CommitmentManagementError.possibleDuplicate(existingNames: ["Gym Membership"])) {
            try CommitmentManagement.createCommitment(
                onceOffDraft(name: "gym  membership", categoryID: category.id),
                accountingDay: 1,
                in: context
            )
        }
        // Punctuation-only difference normalizes to the same name.
        #expect(throws: CommitmentManagementError.possibleDuplicate(existingNames: ["Gym Membership"])) {
            try CommitmentManagement.createCommitment(
                onceOffDraft(name: "Gym-Membership", categoryID: category.id),
                accountingDay: 1,
                in: context
            )
        }
        #expect(try context.fetch(FetchDescriptor<CommitmentRecord>()).count == 1)
    }

    @MainActor
    @Test("AC-008 names outside the near-match distance do not warn, at both thresholds")
    func clearlyDistinctNamesDoNotWarn() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        _ = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Netflix", categoryID: category.id),
            accountingDay: 1,
            in: context
        )
        _ = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Gym", categoryID: category.id),
            accountingDay: 1,
            in: context
        )
        _ = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Car insurance", categoryID: category.id),
            accountingDay: 1,
            in: context
        )

        // Four substitutions from a seven-character name: outside the two-edit window.
        _ = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Nexxxxx", categoryID: category.id),
            accountingDay: 1,
            in: context
        )
        // Two inserts from a three-character name: outside the one-edit window.
        _ = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Gym22", categoryID: category.id),
            accountingDay: 1,
            in: context
        )
        // A longer deliberate variant, seven inserts away: no warning.
        _ = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Car insurance premium", categoryID: category.id),
            accountingDay: 1,
            in: context
        )
        #expect(try context.fetch(FetchDescriptor<CommitmentRecord>()).count == 6)
    }

    @MainActor
    @Test("AC-008 the near-match boundary warns at the threshold edit distance")
    func nearMatchWarnsAtThresholdDistance() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        _ = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Netflix", categoryID: category.id),
            accountingDay: 1,
            in: context
        )
        // Exactly two substitutions from a seven-character name: warns at the boundary.
        #expect(throws: CommitmentManagementError.possibleDuplicate(existingNames: ["Netflix"])) {
            try CommitmentManagement.createCommitment(
                onceOffDraft(name: "Netfxxx", categoryID: category.id),
                accountingDay: 1,
                in: context
            )
        }

        _ = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Gym", categoryID: category.id),
            accountingDay: 1,
            in: context
        )
        // Exactly one insert from a three-character name: warns at the boundary.
        #expect(throws: CommitmentManagementError.possibleDuplicate(existingNames: ["Gym"])) {
            try CommitmentManagement.createCommitment(
                onceOffDraft(name: "Gym2", categoryID: category.id),
                accountingDay: 1,
                in: context
            )
        }
        #expect(try context.fetch(FetchDescriptor<CommitmentRecord>()).count == 2)
    }

    @MainActor
    @Test("AC-008 near-match ignores ended commitments and also warns on edit")
    func nearDuplicateScopeAndEditPath() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        let ended = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Car insurance", categoryID: category.id, due: "2026-12-15"),
            accountingDay: 1,
            in: context
        )
        try CommitmentManagement.endCommitment(
            id: ended.id,
            effectiveEndDate: date("2026-12-16"),
            in: context
        )

        // Ended commitments no longer warn: the near-match is allowed immediately.
        _ = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Car insurnce", categoryID: category.id, due: "2026-12-17"),
            accountingDay: 1,
            in: context
        )

        let second = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Vehicle cover", categoryID: category.id, due: "2026-12-18"),
            accountingDay: 1,
            in: context
        )

        // Editing a name onto an active near-duplicate warns with that record's name.
        var editDraft = CommitmentDraft()
        editDraft.name = "car INSURNCE"
        editDraft.categoryID = category.id
        editDraft.kind = .onceOff
        editDraft.onceOffDueDate = try date("2026-12-18")
        let validatedEdit = try #require(CommitmentDraftValidation.validated(editDraft))
        #expect(throws: CommitmentManagementError.possibleDuplicate(existingNames: ["Car insurnce"])) {
            try CommitmentManagement.updateCommitment(
                id: second.id,
                with: validatedEdit,
                in: context
            )
        }

        // Deliberate continuation on edit applies the change; no merge happens.
        try CommitmentManagement.updateCommitment(
            id: second.id,
            with: validatedEdit,
            allowDuplicate: true,
            in: context
        )
        #expect(second.name == "car INSURNCE")
        #expect(try context.fetch(FetchDescriptor<CommitmentRecord>()).count == 3)
    }

}
