import Foundation
import SwiftData
import Testing
@testable import Account

struct CommitmentManagementTests {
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

    @MainActor
    @Test("AC-005 after a failed save the entered values stay on the draft and only the missing fields need correcting")
    func correctingAnInvalidDraftKeepsEnteredValuesAndSaves() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        // The user entered a name, amount, currency and note but missed category and type.
        var draft = CommitmentDraft()
        draft.name = "Rent"
        draft.amountText = "8500.50"
        draft.currencyCode = "ZAR"
        draft.note = "Monthly"
        let firstIssues = CommitmentDraftValidation.issues(in: draft).map(\.field)
        #expect(firstIssues.contains(.category))
        #expect(firstIssues.contains(.kind))
        #expect(CommitmentDraftValidation.validated(draft) == nil)

        // Correcting only the missing fields validates; no valid value was re-entered.
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2026-12-15")
        #expect(CommitmentDraftValidation.issues(in: draft).isEmpty)
        let record = try CommitmentManagement.createCommitment(
            try #require(CommitmentDraftValidation.validated(draft)),
            accountingDay: 1,
            in: context
        )
        #expect(record.name == "Rent")
        #expect(record.amountCanonical == "8500.5")
        #expect(record.currencyCode == "ZAR")
        #expect(record.note == "Monthly")
    }

    @MainActor
    @Test("AC-006 a once-off created after its due date is accepted in an earlier unanswered period and in a future period")
    func dueDateInEarlierUnansweredOrFuturePeriodIsAccepted() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-20T12:00:00Z"))

        // Earlier unanswered period: November 2026 is in the past but was never
        // completed, so creation is allowed and the commitment is eligible there.
        let earlier = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "November top-up", categoryID: category.id, due: "2026-11-15"),
            accountingDay: 1,
            in: context,
            now: now
        )
        let november = try #require(try MonthlyAccountStore.begin(
            period: AccountingPeriod(startDate: date("2026-11-01"), endDate: date("2026-11-30")),
            in: context
        ))
        #expect(
            try MonthlyAccountStore.walkthroughEntries(for: november.id, sort: .alphabetical, in: context)
                .map(\.commitmentID) == [earlier.id]
        )

        // Future period: also allowed. It is not eligible in the current period,
        // and appears in its own period when that period is begun.
        let future = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "February rates", categoryID: category.id, due: "2027-02-15"),
            accountingDay: 1,
            in: context,
            now: now
        )
        // The current period has no eligible commitments, so beginning it creates
        // nothing (AC-020): neither the earlier-period nor the future commitment leaks in.
        #expect(
            try MonthlyAccountStore.begin(
                period: AccountingPeriod(startDate: date("2026-12-01"), endDate: date("2026-12-31")),
                in: context
            ) == nil
        )
        let february = try #require(try MonthlyAccountStore.begin(
            period: AccountingPeriod(startDate: date("2027-02-01"), endDate: date("2027-02-28")),
            in: context
        ))
        #expect(
            try MonthlyAccountStore.walkthroughEntries(for: february.id, sort: .alphabetical, in: context)
                .map(\.commitmentID) == [future.id]
        )
    }

    @Test("AC-007 recurrence is anchored to the first due date while the activation date gates earlier occurrences")
    func recurringEligibilityHonorsAnchorAndActivationDates() throws {
        let schedule = CommitmentSchedule(
            kind: .recurring(
                anchorDate: try date("2027-01-10"),
                frequency: .monthly,
                interval: 1,
                activationDate: try date("2027-03-01")
            )
        )
        // Periods before activation have no eligible occurrences even though the
        // anchor day recurs in them.
        let january = try AccountingCalendarEngine.period(containing: try date("2027-01-20"), accountingDay: 1)
        let february = try AccountingCalendarEngine.period(containing: try date("2027-02-20"), accountingDay: 1)
        #expect(try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: schedule, in: january).isEmpty)
        #expect(try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: schedule, in: february).isEmpty)

        // From activation onward the occurrences land on the anchor day (the first
        // due date's day), not on the activation day.
        let march = try AccountingCalendarEngine.period(containing: try date("2027-03-20"), accountingDay: 1)
        let april = try AccountingCalendarEngine.period(containing: try date("2027-04-20"), accountingDay: 1)
        #expect(
            try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: schedule, in: march)
                .map(\.iso8601) == ["2027-03-10"]
        )
        #expect(
            try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: schedule, in: april)
                .map(\.iso8601) == ["2027-04-10"]
        )
    }

    @MainActor
    @Test("AC-009 an explicit zero amount persists as zero, distinct from a blank amount staying absent")
    func zeroAndAbsentAmountsPersistDistinctly() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        let zero = try CommitmentManagement.createCommitment(
            onceOffDraft(
                name: "Free trial ends",
                categoryID: category.id,
                due: "2026-12-15",
                amount: "0",
                currency: "ZAR"
            ),
            accountingDay: 1,
            in: context
        )
        let absent = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Call mum", categoryID: category.id, due: "2026-12-16"),
            accountingDay: 1,
            in: context
        )
        #expect(zero.amountCanonical == "0")
        #expect(zero.currencyCode == "ZAR")
        #expect(absent.amountCanonical == nil)
        #expect(absent.currencyCode == nil)
    }

    @MainActor
    @Test("AC-010 the combined edit and delete journey keeps answers on the unfinished account and never touches the completed snapshot")
    func editAndDeleteJourneyPreservesAnswersAndCompletedSnapshot() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        let record = try CommitmentManagement.createCommitment(
            onceOffDraft(categoryID: category.id, due: "2026-12-15"),
            accountingDay: 1,
            in: context
        )

        // October finished with this commitment answered kept.
        let october = try #require(try AccountPersistenceOperations.startOrResumeWorkingAccount(
            periodStartDate: date("2026-10-01"),
            periodEndDate: date("2026-10-31"),
            eligibleCommitmentIDs: [record.id],
            in: context
        ))
        let octoberEntry = try #require(
            context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
                .first(where: { $0.workingAccountID == october.id })
        )
        try AccountPersistenceOperations.saveAnswer(
            entryID: octoberEntry.id, answer: .kept, note: nil, in: context
        )
        _ = try AccountHistoryStore.complete(
            accountID: october.id,
            in: context,
            now: try #require(ISO8601DateFormatter().date(from: "2026-11-01T10:00:00Z"))
        )

        // December is unfinished with an answer and a note on the same commitment.
        let december = try #require(try AccountPersistenceOperations.startOrResumeWorkingAccount(
            periodStartDate: date("2026-12-01"),
            periodEndDate: date("2026-12-31"),
            eligibleCommitmentIDs: [record.id],
            in: context
        ))
        let decemberEntry = try #require(
            context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
                .first(where: { $0.workingAccountID == december.id })
        )
        try AccountPersistenceOperations.saveAnswer(
            entryID: decemberEntry.id, answer: .partlyKept, note: "Half", in: context
        )

        // Edit 1: name and amount change; the answer and note survive.
        var nameEdit = CommitmentDraft()
        nameEdit.name = "Pay back Thabo (updated)"
        nameEdit.categoryID = category.id
        nameEdit.kind = .onceOff
        nameEdit.onceOffDueDate = try date("2026-12-15")
        nameEdit.amountText = "250"
        nameEdit.currencyCode = "ZAR"
        try CommitmentManagement.updateCommitment(
            id: record.id,
            with: try #require(CommitmentDraftValidation.validated(nameEdit)),
            in: context
        )
        let afterNameEdit = try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
            .filter { $0.workingAccountID == december.id }
        #expect(afterNameEdit.count == 1)
        #expect(afterNameEdit.first?.answerRawValue == AccountAnswer.partlyKept.rawValue)
        #expect(afterNameEdit.first?.note == "Half")
        // The completed snapshot keeps the details it captured at completion.
        let snapshots = try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>())
        #expect(snapshots.count == 1)
        #expect(
            try context.fetch(FetchDescriptor<CompletedAccountEntrySnapshotRecord>())
                .first?.commitmentName == "Pay back Thabo"
        )

        // Edit 2: the due date moves out of December; the entry leaves the
        // unfinished account. Moving it back adds a fresh unanswered entry.
        var eligibilityEdit = CommitmentDraft()
        eligibilityEdit.name = "Pay back Thabo (updated)"
        eligibilityEdit.categoryID = category.id
        eligibilityEdit.kind = .onceOff
        eligibilityEdit.onceOffDueDate = try date("2027-01-15")
        try CommitmentManagement.updateCommitment(
            id: record.id,
            with: try #require(CommitmentDraftValidation.validated(eligibilityEdit)),
            in: context
        )
        #expect(
            try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
                .contains(where: { $0.workingAccountID == december.id }) == false
        )
        eligibilityEdit.onceOffDueDate = try date("2026-12-20")
        try CommitmentManagement.updateCommitment(
            id: record.id,
            with: try #require(CommitmentDraftValidation.validated(eligibilityEdit)),
            in: context
        )
        let readded = try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
            .filter { $0.workingAccountID == december.id }
        #expect(readded.count == 1)
        #expect(readded.first?.answerRawValue == nil)

        // Delete: working entries go with the commitment; the completed snapshot
        // and its captured details are untouched.
        try AccountPersistenceOperations.deleteCommitment(id: record.id, in: context)
        #expect(try context.fetch(FetchDescriptor<CommitmentRecord>()).isEmpty)
        #expect(
            try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
                .contains(where: { $0.workingAccountID == december.id }) == false
        )
        #expect(try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>()).count == 1)
        let snapshotEntries = try context.fetch(FetchDescriptor<CompletedAccountEntrySnapshotRecord>())
        #expect(snapshotEntries.count == 1)
        #expect(snapshotEntries.first?.commitmentName == "Pay back Thabo")
        #expect(snapshotEntries.first?.answerRawValue == AccountAnswer.kept.rawValue)
    }

    @MainActor
    @Test("AC-011 renaming a custom category updates the list at once; deletion stays blocked until its commitments move")
    func renameUpdatesListWhileDeletionRequiresReassignment() throws {
        let container = try makeContainer()
        let category = try seededCategory(container)
        let context = container.mainContext

        let custom = try CommitmentManagement.createCustomCategory(name: "Subscriptions", in: context)
        let record = try CommitmentManagement.createCommitment(
            onceOffDraft(name: "Internet", categoryID: custom.id),
            accountingDay: 1,
            in: context
        )

        try CommitmentManagement.renameCategory(id: custom.id, to: "Digital services", in: context)
        // The commitments list reflects the new name immediately.
        let items = CommitmentListQueryEngine.makeItems(
            commitments: try context.fetch(FetchDescriptor<CommitmentRecord>()),
            categories: try context.fetch(FetchDescriptor<CategoryRecord>())
        )
        #expect(items.first(where: { $0.id == record.id })?.categoryName == "Digital services")

        // Deletion is still blocked while the active commitment references it.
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
        let itemsAfter = CommitmentListQueryEngine.makeItems(
            commitments: try context.fetch(FetchDescriptor<CommitmentRecord>()),
            categories: try context.fetch(FetchDescriptor<CategoryRecord>())
        )
        #expect(itemsAfter.first(where: { $0.id == record.id })?.categoryName == "Household")
    }

}

