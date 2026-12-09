import Foundation
import SwiftData
import Testing
@testable import Account

struct MonthlyAccountStoreTests {
    /// Deterministic fault for rollback tests: thrown after a mutation to prove the
    /// catch-plus-rollback path discards it.
    private struct InjectedFailure: Error {}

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
    private func category(_ container: ModelContainer) throws -> CategoryRecord {
        let context = container.mainContext
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        return try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
    }

    @MainActor
    private func onceOff(
        _ container: ModelContainer,
        name: String = "Pay back Thabo",
        due: String
    ) throws -> CommitmentRecord {
        let category = try category(container)
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date(due)
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        return try CommitmentManagement.createCommitment(
            validated,
            accountingDay: 1,
            in: container.mainContext
        )
    }

    @MainActor
    private func january2027() throws -> AccountingPeriod {
        try AccountingCalendarEngine.period(containing: date("2027-01-15"), accountingDay: 1)
    }

    @MainActor
    private func entryCount(_ container: ModelContainer, accountID: UUID) throws -> Int {
        try container.mainContext.fetch(FetchDescriptor<WorkingAccountEntryRecord>(
            predicate: #Predicate { $0.workingAccountID == accountID }
        )).count
    }

    @MainActor
    @Test("Stage 2: a completed period's overview exposes its latest completed snapshot")
    func completedOverviewExposesLatestCompletedSnapshot() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try onceOff(container, due: "2027-01-10")
        let period = try january2027()
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        for entry in entries {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        let snapshot = try AccountHistoryStore.complete(accountID: account.id, in: context)

        let overview = try MonthlyAccountStore.overview(for: period, in: context)
        #expect(overview.availability == .completed)
        #expect(overview.latestCompletedSnapshotID == snapshot.id)
        let current = try MonthlyAccountStore.currentPeriodOverview(
            accountingDay: 1,
            in: context,
            today: date("2027-01-20")
        )
        #expect(current.availability == .completed)
        #expect(current.latestCompletedSnapshotID == snapshot.id)
    }

    @MainActor
    @Test("Stage 2: after an amendment completes, the overview points at the newer completed version")
    func completedOverviewTracksNewestVersion() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try onceOff(container, due: "2027-01-10")
        let period = try january2027()
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        for entry in entries {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        let first = try AccountHistoryStore.complete(accountID: account.id, in: context)
        #expect(try MonthlyAccountStore.overview(for: period, in: context).latestCompletedSnapshotID == first.id)

        let amendment = try AccountHistoryStore.reopen(snapshotID: first.id, in: context)
        let amendmentEntries = try MonthlyAccountStore.walkthroughEntries(for: amendment.id, sort: .alphabetical, in: context)
        for entry in amendmentEntries {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        let second = try AccountHistoryStore.complete(accountID: amendment.id, in: context)

        let overview = try MonthlyAccountStore.overview(for: period, in: context)
        #expect(overview.availability == .completed)
        #expect(overview.latestCompletedSnapshotID == second.id)
        #expect(second.versionNumber == first.versionNumber + 1)
    }

    @MainActor
    @Test("AC-020: an empty period creates no account, session or durable record")
    func emptyPeriodCreatesNothing() throws {
        let container = try makeContainer()
        let period = try january2027()

        let account = try MonthlyAccountStore.begin(period: period, in: container.mainContext)
        #expect(account == nil)
        #expect(try container.mainContext.fetch(FetchDescriptor<WorkingAccountRecord>()).isEmpty)

        let overview = try MonthlyAccountStore.overview(for: period, in: container.mainContext)
        #expect(overview.availability == .empty)
    }

    @MainActor
    @Test("AC-020: eligibility arriving after an empty period makes accounting available without creating an empty account")
    func lateEligibilityMakesEmptyPeriodAvailable() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let period = try january2027()

        #expect(try MonthlyAccountStore.overview(for: period, in: context).availability == .empty)
        #expect(try MonthlyAccountStore.begin(period: period, in: context) == nil)
        #expect(try context.fetch(FetchDescriptor<WorkingAccountRecord>()).isEmpty)

        _ = try onceOff(container, name: "Water bill", due: "2027-01-25")

        let newlyAvailable = try MonthlyAccountStore.overview(for: period, in: context)
        #expect(newlyAvailable.availability == .available)

        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(
            for: account.id, sort: .alphabetical, in: context
        )
        #expect(entries.count == 1)
        #expect(entries[0].name == "Water bill")
        #expect(entries[0].answer == nil)
        #expect(try context.fetch(FetchDescriptor<WorkingAccountRecord>()).count == 1)
    }

    @MainActor
    @Test("Beginning creates one entry per eligible commitment; resuming is idempotent")
    func beginAndResumeAreIdempotent() throws {
        let container = try makeContainer()
        _ = try onceOff(container, due: "2027-01-20")
        let period = try january2027()
        let context = container.mainContext

        let first = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        #expect(try entryCount(container, accountID: first.id) == 1)

        let second = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        #expect(second.id == first.id)
        #expect(try entryCount(container, accountID: first.id) == 1)

        let overview = try MonthlyAccountStore.overview(for: period, in: context)
        #expect(overview.availability == .inProgress)
    }

    @MainActor
    @Test("AC-021b AC-048: monthly walkthrough applies category grouping and selected sort preference")
    func walkthroughAppliesGroupingAndSortPreferences() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try category(container)
        let categories = try context.fetch(FetchDescriptor<CategoryRecord>())
        let household = try #require(categories.first { $0.canonicalKey == "household" })
        let car = try #require(categories.first { $0.canonicalKey == "car" })

        let laterHousehold = try onceOff(container, name: "Later household", due: "2027-01-20")
        laterHousehold.categoryID = household.id
        let earlierCar = try onceOff(container, name: "Earlier car", due: "2027-01-10")
        earlierCar.categoryID = car.id
        let earliestHousehold = try onceOff(container, name: "Earliest household", due: "2027-01-05")
        earliestHousehold.categoryID = household.id

        let account = try #require(try MonthlyAccountStore.begin(period: january2027(), in: context))
        let initialEntries = try MonthlyAccountStore.walkthroughEntries(
            for: account.id, sort: .dueDate, groupingEnabled: true, in: context
        )
        let carEntry = try #require(initialEntries.first { $0.commitmentID == earlierCar.id })
        try MonthlyAccountStore.recordAnswer(
            entryID: carEntry.id, answer: .kept, note: "Insured", in: context
        )

        let grouped = try MonthlyAccountStore.walkthroughEntries(
            for: account.id, sort: .dueDate, groupingEnabled: true, in: context
        )
        #expect(grouped.map(\.categoryName) == ["Household", "Household", "Car"])
        #expect(grouped.map(\.name) == ["Earliest household", "Later household", "Earlier car"])

        let ungrouped = try MonthlyAccountStore.walkthroughEntries(
            for: account.id, sort: .dueDate, groupingEnabled: false, in: context
        )
        #expect(ungrouped.map(\.name) == ["Earliest household", "Earlier car", "Later household"])
        #expect(Set(ungrouped.map(\.commitmentID)) == Set(grouped.map(\.commitmentID)))
        #expect(grouped.first { $0.commitmentID == earlierCar.id }?.answer == .kept)
        #expect(grouped.first { $0.commitmentID == earlierCar.id }?.note == "Insured")
        #expect(ungrouped.first { $0.commitmentID == earlierCar.id }?.answer == .kept)
        #expect(ungrouped.first { $0.commitmentID == earlierCar.id }?.note == "Insured")
    }

    @MainActor
    @Test("AC-022: answers and notes persist immediately and the account resumes at the first unanswered entry")
    func answersPersistAndResume() throws {
        let container = try makeContainer()
        _ = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        _ = try onceOff(container, name: "Zebra", due: "2027-01-20")
        let period = try january2027()
        let context = container.mainContext
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))

        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        let first = try #require(entries.first)
        try MonthlyAccountStore.recordAnswer(entryID: first.id, answer: .kept, note: "  Paid early  ", in: context)

        // A fresh fetch over the same container sees the confirmed save (AC-022, AC-047).
        let reloaded = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(reloaded[0].answer == .kept)
        #expect(reloaded[0].note == "Paid early")
        #expect(reloaded[0].lastSavedAt != nil)
        #expect(reloaded[1].answer == nil)
        #expect(MonthlyAccountEngine.resumeIndex(of: reloaded) == 1)
        #expect(!MonthlyAccountEngine.canComplete(reloaded))

        try MonthlyAccountStore.recordAnswer(entryID: reloaded[1].id, answer: .notKept, note: nil, in: context)
        let complete = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(MonthlyAccountEngine.canComplete(complete))
    }

    @MainActor
    @Test("A blank note is stored as absent, never as empty text")
    func blankNoteStoredAsAbsent() throws {
        let container = try makeContainer()
        _ = try onceOff(container, due: "2027-01-20")
        let context = container.mainContext
        let account = try #require(try MonthlyAccountStore.begin(period: try january2027(), in: context))
        let entry = try #require(try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context).first)

        try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: "   ", in: context)
        let reloaded = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(reloaded[0].note == nil)
    }

    @MainActor
    @Test("AC-021a: a commitment that becomes eligible mid-period is added unanswered; existing answers survive")
    func lateEligibilityAddsUnansweredEntry() throws {
        let container = try makeContainer()
        let first = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        let period = try january2027()
        let context = container.mainContext
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))

        let entry = try #require(try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context).first)
        try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)

        // Created later in the same period (AC-021a case 3, Decision 10/89).
        _ = try onceOff(container, name: "Zebra", due: "2027-01-25")
        _ = try MonthlyAccountStore.begin(period: period, in: context)

        let reloaded = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(reloaded.count == 2)
        #expect(reloaded[0].answer == .kept)
        #expect(reloaded[1].name == "Zebra")
        #expect(reloaded[1].answer == nil)
        #expect(reloaded[1].commitmentID != first.id)
    }

    @MainActor
    @Test("AC-021a: an edit that moves the due date out of the period removes the entry; still-eligible entries keep answers")
    func editRemovingEligibilityRemovesEntry() throws {
        let container = try makeContainer()
        let staying = try onceOff(container, name: "Aardvark", due: "2027-01-10")
        let moving = try onceOff(container, name: "Zebra", due: "2027-01-20")
        let period = try january2027()
        let context = container.mainContext
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        try MonthlyAccountStore.recordAnswer(entryID: entries[0].id, answer: .kept, note: nil, in: context)
        try MonthlyAccountStore.recordAnswer(entryID: entries[1].id, answer: .notKept, note: nil, in: context)

        // Move Zebra's due date to February (AC-021a case 4).
        let category = try category(container)
        var draft = CommitmentDraft()
        draft.name = "Zebra"
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2027-02-05")
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        try CommitmentManagement.updateCommitment(id: moving.id, with: validated, in: context)
        _ = try MonthlyAccountStore.begin(period: period, in: context)

        let reloaded = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(reloaded.count == 1)
        #expect(reloaded[0].commitmentID == staying.id)
        #expect(reloaded[0].answer == .kept)
    }

    @MainActor
    @Test("AC-024: a missed period stays available as unanswered and can be completed later")
    func missedPeriodsStayAvailable() throws {
        let container = try makeContainer()
        _ = try onceOff(container, due: "2027-01-20")
        let context = container.mainContext

        let overviews = try MonthlyAccountStore.unansweredPeriodOverviews(
            accountingDay: 1,
            in: context,
            today: date("2027-03-10")
        )
        #expect(overviews.count == 1)
        #expect(overviews[0].period.startDate == (try date("2027-01-01")))
        #expect(overviews[0].availability == .available)

        // The missed period can still be begun and answered later.
        let account = try #require(try MonthlyAccountStore.begin(period: overviews[0].period, in: context))
        #expect(try entryCount(container, accountID: account.id) == 1)
    }

    @MainActor
    @Test("AC-023: closing a partly-kept once-off ends it on its due date and keeps the period answer")
    func closePathEndsOriginalAndKeepsAnswer() throws {
        let container = try makeContainer()
        let commitment = try onceOff(container, due: "2027-01-20")
        let period = try january2027()
        let context = container.mainContext
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entry = try #require(try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context).first)
        try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .partlyKept, note: nil, in: context)

        var reloaded = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(MonthlyAccountEngine.requiresOnceOffDecision(reloaded[0]))

        try MonthlyAccountStore.closeOnceOff(commitmentID: commitment.id, in: context)

        let commitmentID = commitment.id
        let record = try #require(context.fetch(FetchDescriptor<CommitmentRecord>(
            predicate: #Predicate { $0.id == commitmentID }
        )).first)
        #expect(record.effectiveEndDateISO == "2027-01-20")

        reloaded = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(reloaded.count == 1)
        #expect(reloaded[0].answer == .partlyKept)
        #expect(!MonthlyAccountEngine.requiresOnceOffDecision(reloaded[0]))
    }

    @MainActor
    @Test("AC-023: carry forward creates a user-confirmed replacement and never assumes the remainder")
    func carryForwardPathCreatesConfirmedReplacement() throws {
        let container = try makeContainer()
        let original = try onceOff(container, name: "Pay back Thabo", due: "2027-01-20")
        let period = try january2027()
        let context = container.mainContext
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entry = try #require(try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context).first)
        try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .partlyKept, note: nil, in: context)

        // The user confirms the carried details; the amount is left absent (AC-023).
        let category = try category(container)
        var draft = CommitmentDraft()
        draft.name = "Pay back Thabo"
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2027-02-10")
        let validated = try #require(CommitmentDraftValidation.validated(draft))

        try MonthlyAccountStore.carryForwardOnceOff(
            replacement: validated,
            endingOriginalID: original.id,
            accountingDay: 1,
            in: context
        )

        let all = try context.fetch(FetchDescriptor<CommitmentRecord>())
        #expect(all.count == 2)
        let replacement = try #require(all.first { $0.id != original.id })
        #expect(replacement.effectiveEndDateISO == nil)
        #expect(replacement.amountCanonical == nil)
        #expect(replacement.dueDateISO == "2027-02-10")
        let originalRecord = try #require(all.first { $0.id == original.id })
        #expect(originalRecord.effectiveEndDateISO == "2027-01-20")

        // The original's answer in the finished period survives the carry.
        let reloaded = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(reloaded.count == 1)
        #expect(reloaded[0].answer == .partlyKept)
    }

    @MainActor
    @Test("AC-023: carry-forward preserves only the amount explicitly confirmed in the replacement")
    func carryForwardPersistsUserConfirmedAmountWithoutCalculatingRemainder() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let category = try category(container)

        var originalDraft = CommitmentDraft()
        originalDraft.name = "Pay back Thabo"
        originalDraft.categoryID = category.id
        originalDraft.kind = .onceOff
        originalDraft.onceOffDueDate = try date("2027-01-20")
        originalDraft.amountText = "500"
        originalDraft.currencyCode = "ZAR"
        let originalValidated = try #require(CommitmentDraftValidation.validated(originalDraft))
        let original = try CommitmentManagement.createCommitment(
            originalValidated,
            accountingDay: 1,
            in: context
        )

        let period = try january2027()
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entry = try #require(
            try MonthlyAccountStore.walkthroughEntries(
                for: account.id,
                sort: .alphabetical,
                in: context
            ).first
        )
        try MonthlyAccountStore.recordAnswer(
            entryID: entry.id,
            answer: .partlyKept,
            note: "Remainder agreed separately",
            in: context
        )

        // The replacement amount is explicitly supplied by the user; it is not
        // calculated as a difference from the original R500 commitment.
        var replacementDraft = CommitmentDraft()
        replacementDraft.name = "Pay back Thabo"
        replacementDraft.categoryID = category.id
        replacementDraft.kind = .onceOff
        replacementDraft.onceOffDueDate = try date("2027-02-10")
        replacementDraft.amountText = "125"
        replacementDraft.currencyCode = "ZAR"
        let replacementValidated = try #require(
            CommitmentDraftValidation.validated(replacementDraft)
        )

        try MonthlyAccountStore.carryForwardOnceOff(
            replacement: replacementValidated,
            endingOriginalID: original.id,
            accountingDay: 1,
            in: context
        )

        let all = try context.fetch(FetchDescriptor<CommitmentRecord>())
        #expect(all.count == 2)
        let replacement = try #require(all.first { $0.id != original.id })
        #expect(replacement.amountCanonical == "125")
        #expect(replacement.currencyCode == "ZAR")
        #expect(replacement.dueDateISO == "2027-02-10")
        let endedOriginal = try #require(all.first { $0.id == original.id })
        #expect(endedOriginal.amountCanonical == "500")
        #expect(endedOriginal.effectiveEndDateISO == "2027-01-20")

        let preservedEntry = try #require(
            try MonthlyAccountStore.walkthroughEntries(
                for: account.id,
                sort: .alphabetical,
                in: context
            ).first
        )
        #expect(preservedEntry.answer == .partlyKept)
        #expect(preservedEntry.note == "Remainder agreed separately")
    }

    @MainActor
    @Test("AC-023: a failed carry-forward persists nothing - replacement and closure are one transaction")
    func carryForwardFailureLeavesNoPartialResult() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let category = try category(container)
        var draft = CommitmentDraft()
        draft.name = "Pay back Thabo"
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2027-02-10")
        let validated = try #require(CommitmentDraftValidation.validated(draft))

        // The original is missing, so the carry must fail. The replacement must NOT
        // persist on its own: under the old two-step flow it was created first and
        // survived the failure, leaving an active replacement the user never confirmed.
        #expect(throws: CommitmentManagementError.commitmentNotFound) {
            try MonthlyAccountStore.carryForwardOnceOff(
                replacement: validated,
                endingOriginalID: UUID(),
                accountingDay: 1,
                in: context
            )
        }
        #expect(try context.fetch(FetchDescriptor<CommitmentRecord>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<WorkingAccountRecord>()).isEmpty)
    }

    @MainActor
    @Test("AC-023: a failure partway through the carry transaction rolls the replacement back")
    func carryForwardRollsBackWhenOriginalCannotClose() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let category = try category(container)

        // The original is RECURRING: carry-forward is a once-off concept (Decision 6),
        // and the once-off check runs inside the transaction, after the replacement
        // insert. The throw therefore happens partway through, and the transaction must
        // roll the inserted replacement back with it.
        var recurringDraft = CommitmentDraft()
        recurringDraft.name = "Rent"
        recurringDraft.categoryID = category.id
        recurringDraft.kind = .recurring
        recurringDraft.recurringActivationDate = try date("2027-01-01")
        recurringDraft.recurringFirstDueDate = try date("2027-01-31")
        recurringDraft.recurringFrequency = .monthly
        let recurringValidated = try #require(CommitmentDraftValidation.validated(recurringDraft))
        let original = try CommitmentManagement.createCommitment(recurringValidated, accountingDay: 1, in: context)

        var draft = CommitmentDraft()
        draft.name = "Rent top-up"
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2027-02-10")
        let validated = try #require(CommitmentDraftValidation.validated(draft))

        #expect(throws: CommitmentManagementError.carryForwardRequiresOnceOffOriginal) {
            try MonthlyAccountStore.carryForwardOnceOff(
                replacement: validated,
                endingOriginalID: original.id,
                accountingDay: 1,
                in: context
            )
        }

        // Rollback proof: no replacement persisted, and the original is untouched.
        let all = try context.fetch(FetchDescriptor<CommitmentRecord>())
        #expect(all.count == 1)
        #expect(all.first?.id == original.id)
        #expect(all.first?.effectiveEndDateISO == nil)
        #expect(try context.fetch(FetchDescriptor<WorkingAccountRecord>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>()).isEmpty)
    }

    @MainActor
    @Test("AC-023: catch plus context.rollback discards an uncommitted insert and mutation")
    func explicitRollbackDiscardsUncommittedInsertAndMutation() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let category = try category(container)

        // The write paths guarantee atomicity with do/catch plus context.rollback()
        // because a throw from context.transaction alone does not discard pending
        // changes on this platform. Since the platform already broke the documented
        // behavior once, the replacement mechanism is locked in here directly: a
        // failure AFTER an insert and a mutation must leave the store untouched.
        var draft = CommitmentDraft()
        draft.name = "Rent"
        draft.categoryID = category.id
        draft.kind = .recurring
        draft.recurringActivationDate = try date("2027-01-01")
        draft.recurringFirstDueDate = try date("2027-01-31")
        draft.recurringFrequency = .monthly
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let original = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
        try context.save()

        #expect(throws: InjectedFailure.self) {
            try context.transaction {
                do {
                    // The mutation-then-failure shape every write path guards
                    // against: an inserted replacement and a modified original.
                    context.insert(CommitmentRecord(
                        name: "Rent top-up",
                        categoryID: category.id,
                        kindRawValue: CommitmentKind.onceOff.rawValue,
                        createdAt: .now,
                        updatedAt: .now
                    ))
                    original.effectiveEndDateISO = "2027-01-20"
                    throw InjectedFailure()
                } catch {
                    context.rollback()
                    throw error
                }
            }
        }

        let all = try context.fetch(FetchDescriptor<CommitmentRecord>())
        #expect(all.count == 1)
        #expect(all.first?.id == original.id)
        #expect(all.first?.effectiveEndDateISO == nil)
    }

    @MainActor
    @Test("AC-023: a write rejects an unsaved shared context without saving or discarding user edits")
    func carryForwardRejectsUnrelatedPendingChanges() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let category = try category(container)

        var recurringDraft = CommitmentDraft()
        recurringDraft.name = "Rent"
        recurringDraft.categoryID = category.id
        recurringDraft.kind = .recurring
        recurringDraft.recurringActivationDate = try date("2027-01-01")
        recurringDraft.recurringFirstDueDate = try date("2027-01-31")
        recurringDraft.recurringFrequency = .monthly
        let recurringValidated = try #require(CommitmentDraftValidation.validated(recurringDraft))
        let original = try CommitmentManagement.createCommitment(recurringValidated, accountingDay: 1, in: context)

        let unrelated = CommitmentRecord(
            name: "Gym",
            categoryID: category.id,
            kindRawValue: CommitmentKind.recurring.rawValue,
            createdAt: .now,
            updatedAt: .now
        )
        context.insert(unrelated)

        var draft = CommitmentDraft()
        draft.name = "Rent top-up"
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2027-02-10")
        let validated = try #require(CommitmentDraftValidation.validated(draft))

        #expect(throws: CommitmentManagementError.unsavedChangesMustBeSaved) {
            try MonthlyAccountStore.carryForwardOnceOff(
                replacement: validated,
                endingOriginalID: original.id,
                accountingDay: 1,
                in: context
            )
        }

        #expect(context.hasChanges)
        let inMemory = try context.fetch(FetchDescriptor<CommitmentRecord>())
        #expect(inMemory.count == 2)
        #expect(inMemory.contains { $0.id == original.id })
        #expect(inMemory.contains { $0.id == unrelated.id })
        #expect(inMemory.first { $0.id == original.id }?.effectiveEndDateISO == nil)

        let freshContext = ModelContext(container)
        let persisted = try freshContext.fetch(FetchDescriptor<CommitmentRecord>())
        #expect(persisted.count == 1)
        #expect(persisted.first?.id == original.id)
    }

    @MainActor
    @Test("An answer can change until completion, but a completed account rejects further answers")
    func completedAccountRejectsAnswers() throws {
        let container = try makeContainer()
        _ = try onceOff(container, due: "2027-01-20")
        let context = container.mainContext
        let account = try #require(try MonthlyAccountStore.begin(period: try january2027(), in: context))
        let entry = try #require(try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context).first)

        try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .partlyKept, note: "half", in: context)
        var reloaded = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(reloaded[0].answer == .partlyKept)
        #expect(reloaded[0].note == "half")

        account.statusRawValue = "completed"
        #expect(throws: PersistenceOperationError.workingAccountNotInProgress) {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        reloaded = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(reloaded[0].answer == .partlyKept)
    }

    @MainActor
    @Test("AC-049: recurring amounts remain per occurrence and one answer covers the period")
    func recurringAmountUsesEligibleOccurrencesWithOnePeriodAnswer() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let category = try category(container)
        var draft = CommitmentDraft()
        draft.name = "Weekly groceries"
        draft.categoryID = category.id
        draft.kind = .recurring
        draft.recurringFirstDueDate = try date("2027-01-05")
        draft.recurringActivationDate = try date("2027-01-01")
        draft.recurringFrequency = .weekly
        draft.amountText = "120"
        draft.currencyCode = "ZAR"
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let commitment = try CommitmentManagement.createCommitment(
            validated,
            accountingDay: 1,
            in: context
        )

        try AccountPersistenceOperations.replacePauseIntervals(
            for: commitment.id,
            with: [try PauseIntervalValue(
                startDate: date("2027-01-12"),
                endDate: date("2027-01-19")
            )],
            in: context
        )
        let period = try january2027()
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(
            for: account.id,
            sort: .alphabetical,
            in: context
        )

        #expect(entries.count == 1)
        let entry = try #require(entries.first)
        #expect(entry.amountCanonical == "120")
        #expect(entry.currencyCode == "ZAR")
        #expect(entry.eligibleOccurrenceDates.map(\.iso8601) == [
            "2027-01-05",
            "2027-01-19",
            "2027-01-26"
        ])

        try MonthlyAccountStore.recordAnswer(
            entryID: entry.id,
            answer: .kept,
            note: nil,
            in: context
        )
        let resumed = try MonthlyAccountStore.walkthroughEntries(
            for: account.id,
            sort: .alphabetical,
            in: context
        )
        #expect(resumed.count == 1)
        #expect(resumed[0].answer == .kept)
        #expect(resumed[0].eligibleOccurrenceDates.count == 3)
    }


    @MainActor
    @Test("AC-024: multiple missed recurring periods remain available newest first and can be started later")
    func multipleMissedRecurringPeriodsRemainAvailableInOrder() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let category = try category(container)
        var draft = CommitmentDraft()
        draft.name = "Weekly groceries"
        draft.categoryID = category.id
        draft.kind = .recurring
        draft.recurringFirstDueDate = try date("2027-01-05")
        draft.recurringActivationDate = try date("2027-01-01")
        draft.recurringFrequency = .weekly
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        _ = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)

        let overviews = try MonthlyAccountStore.unansweredPeriodOverviews(
            accountingDay: 1,
            in: context,
            today: date("2027-03-10")
        )
        #expect(overviews.map { $0.period.startDate.iso8601 } == [
            "2027-03-01",
            "2027-02-01",
            "2027-01-01"
        ])
        #expect(overviews.allSatisfy { $0.availability == .available })

        let januaryStart = try date("2027-01-01")
        let january = try #require(overviews.first { $0.period.startDate == januaryStart })
        let account = try #require(try MonthlyAccountStore.begin(period: january.period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(
            for: account.id,
            sort: .alphabetical,
            in: context
        )
        #expect(entries.count == 1)
        #expect(entries[0].answer == nil)
        #expect(entries[0].eligibleOccurrenceDates.map(\.iso8601) == [
            "2027-01-05",
            "2027-01-12",
            "2027-01-19",
            "2027-01-26"
        ])
    }

    @MainActor
    @Test("AC-049: fortnightly amounts stay per occurrence with one period answer; paused occurrences drop out")
    func fortnightlyAmountUsesEligibleOccurrencesWithOnePeriodAnswer() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let category = try category(container)
        var draft = CommitmentDraft()
        draft.name = "Fortnightly cleaner"
        draft.categoryID = category.id
        draft.kind = .recurring
        draft.recurringFirstDueDate = try date("2027-01-05")
        draft.recurringActivationDate = try date("2027-01-01")
        draft.recurringFrequency = .fortnightly
        draft.amountText = "500"
        draft.currencyCode = "ZAR"
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let commitment = try CommitmentManagement.createCommitment(
            validated,
            accountingDay: 1,
            in: context
        )

        let period = try january2027()
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        var entries = try MonthlyAccountStore.walkthroughEntries(
            for: account.id,
            sort: .alphabetical,
            in: context
        )
        // Fortnightly from 5 January: two occurrences land in January.
        #expect(entries.count == 1)
        #expect(entries[0].amountCanonical == "500")
        #expect(entries[0].eligibleOccurrenceDates.map(\.iso8601) == ["2027-01-05", "2027-01-19"])

        // Pausing across the second occurrence removes it; the amount stays per occurrence.
        try AccountPersistenceOperations.replacePauseIntervals(
            for: commitment.id,
            with: [try PauseIntervalValue(
                startDate: date("2027-01-12"),
                endDate: date("2027-01-26")
            )],
            in: context
        )
        entries = try MonthlyAccountStore.walkthroughEntries(
            for: account.id,
            sort: .alphabetical,
            in: context
        )
        #expect(entries.count == 1)
        #expect(entries[0].amountCanonical == "500")
        #expect(entries[0].eligibleOccurrenceDates.map(\.iso8601) == ["2027-01-05"])

        // One answer covers the whole period whatever the occurrence count.
        try MonthlyAccountStore.recordAnswer(
            entryID: entries[0].id,
            answer: .kept,
            note: nil,
            in: context
        )
        let resumed = try MonthlyAccountStore.walkthroughEntries(
            for: account.id,
            sort: .alphabetical,
            in: context
        )
        #expect(resumed.count == 1)
        #expect(resumed[0].answer == .kept)
        #expect(resumed[0].eligibleOccurrenceDates.map(\.iso8601) == ["2027-01-05"])
    }

    @MainActor
    @Test("AC-020: a recurring commitment activated mid-period makes the period available and enters unanswered")
    func recurringActivationMidPeriodAddsUnansweredEntry() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let period = try january2027()

        // Nothing eligible yet: no account, no session (Decisions 88-89).
        #expect(try MonthlyAccountStore.begin(period: period, in: context) == nil)
        #expect(try MonthlyAccountStore.overview(for: period, in: context).availability == .empty)

        // A weekly commitment whose activation and first due date fall mid-period.
        let category = try category(container)
        var draft = CommitmentDraft()
        draft.name = "Weekly check-in"
        draft.categoryID = category.id
        draft.kind = .recurring
        draft.recurringFirstDueDate = try date("2027-01-19")
        draft.recurringActivationDate = try date("2027-01-19")
        draft.recurringFrequency = .weekly
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        _ = try CommitmentManagement.createCommitment(
            validated,
            accountingDay: 1,
            in: context
        )

        // The period becomes available and the new entry arrives unanswered.
        #expect(try MonthlyAccountStore.overview(for: period, in: context).availability == .available)
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(
            for: account.id,
            sort: .alphabetical,
            in: context
        )
        #expect(entries.count == 1)
        #expect(entries[0].answer == nil)
        #expect(entries[0].eligibleOccurrenceDates.map(\.iso8601) == ["2027-01-19", "2027-01-26"])
    }

    @MainActor
    @Test("AC-024: a missed period can be selected later, answered and completed into history")
    func missedPeriodCompletesIntoHistory() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let category = try category(container)
        var draft = CommitmentDraft()
        draft.name = "Weekly groceries"
        draft.categoryID = category.id
        draft.kind = .recurring
        draft.recurringFirstDueDate = try date("2027-01-05")
        draft.recurringActivationDate = try date("2027-01-01")
        draft.recurringFrequency = .weekly
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        _ = try CommitmentManagement.createCommitment(
            validated,
            accountingDay: 1,
            in: context
        )

        // In April, the missed periods stay listed newest first, after the current one.
        let before = try MonthlyAccountStore.unansweredPeriodOverviews(
            accountingDay: 1,
            in: context,
            today: date("2027-04-10")
        )
        #expect(before.map(\.label) == ["1 Apr \u{2013} 30 Apr", "1 Mar \u{2013} 31 Mar", "1 Feb \u{2013} 28 Feb", "1 Jan \u{2013} 31 Jan"])

        // Selecting the oldest missed period starts it unanswered.
        let january = try january2027()
        let account = try #require(try MonthlyAccountStore.begin(period: january, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(
            for: account.id,
            sort: .alphabetical,
            in: context
        )
        #expect(entries.count == 1)
        #expect(entries[0].answer == nil)

        // Answering and completing it moves it to history; the others stay open.
        try MonthlyAccountStore.recordAnswer(
            entryID: entries[0].id,
            answer: .kept,
            note: "Caught up later",
            in: context
        )
        let snapshot = try AccountHistoryStore.complete(accountID: account.id, in: context)
        #expect(snapshot.periodLineageKey == WorkingAccountRecord.makePeriodLineageKey(
            calendarIdentity: "primary",
            startDateISO: "2027-01-01",
            endDateISO: "2027-01-31"
        ))
        #expect(try MonthlyAccountStore.overview(for: january, in: context).availability == .completed)

        let after = try MonthlyAccountStore.unansweredPeriodOverviews(
            accountingDay: 1,
            in: context,
            today: date("2027-04-10")
        )
        #expect(after.map(\.label) == ["1 Apr \u{2013} 30 Apr", "1 Mar \u{2013} 31 Mar", "1 Feb \u{2013} 28 Feb"])
    }

    @MainActor
    @Test("AC-021a: the four-part January sequence - pause/resume, end, once-off, due-date edit - inspected as one account")
    func fourPartJanuarySequenceAsOneScenario() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let category = try category(container)
        let period = try january2027()

        func weekly(_ name: String) throws -> CommitmentRecord {
            var draft = CommitmentDraft()
            draft.name = name
            draft.categoryID = category.id
            draft.kind = .recurring
            draft.recurringFirstDueDate = try date("2027-01-05")
            draft.recurringActivationDate = try date("2027-01-01")
            draft.recurringFrequency = .weekly
            let validated = try #require(CommitmentDraftValidation.validated(draft))
            return try CommitmentManagement.createCommitment(
                validated,
                accountingDay: 1,
                in: context
            )
        }
        func entries(_ accountID: UUID) throws -> [WalkthroughEntry] {
            try MonthlyAccountStore.walkthroughEntries(
                for: accountID,
                sort: .alphabetical,
                in: context
            )
        }

        let alpha = try weekly("Alpha weekly")
        let bravo = try weekly("Bravo weekly")
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        #expect(try entries(account.id).map(\.name) == ["Alpha weekly", "Bravo weekly"])

        // (1) Pause Alpha from 12 January, resuming 26 January: the paused
        // occurrences drop out once; the resume date is eligible again.
        try AccountPersistenceOperations.replacePauseIntervals(
            for: alpha.id,
            with: [try PauseIntervalValue(
                startDate: date("2027-01-12"),
                endDate: date("2027-01-26")
            )],
            in: context
        )
        _ = try MonthlyAccountStore.begin(period: period, in: context)
        var current = try entries(account.id)
        #expect(current.count == 2)
        #expect(current[0].eligibleOccurrenceDates.map(\.iso8601) == ["2027-01-05", "2027-01-26"])
        #expect(current[1].eligibleOccurrenceDates.map(\.iso8601) == [
            "2027-01-05", "2027-01-12", "2027-01-19", "2027-01-26"
        ])

        // (2) End Bravo effective 20 January: earlier occurrences stay; later ones go.
        try CommitmentManagement.endCommitment(
            id: bravo.id,
            effectiveEndDate: date("2027-01-20"),
            in: context
        )
        _ = try MonthlyAccountStore.begin(period: period, in: context)
        current = try entries(account.id)
        #expect(current.count == 2)
        #expect(current[1].isEnded)
        #expect(current[1].eligibleOccurrenceDates.map(\.iso8601) == [
            "2027-01-05", "2027-01-12", "2027-01-19"
        ])

        // (3) A once-off created mid-period with a due date of 20 January joins unanswered.
        _ = try onceOff(container, name: "Charlie once-off", due: "2027-01-20")
        _ = try MonthlyAccountStore.begin(period: period, in: context)
        current = try entries(account.id)
        #expect(current.count == 3)
        #expect(current[2].name == "Charlie once-off")
        #expect(current[2].answer == nil)
        #expect(current[2].eligibleOccurrenceDates.map(\.iso8601) == ["2027-01-20"])

        // (4) A once-off due 15 January, edited on 18 January to 5 February: it leaves
        // the unfinished January account and appears in February instead.
        let delta = try onceOff(container, name: "Delta once-off", due: "2027-01-15")
        _ = try MonthlyAccountStore.begin(period: period, in: context)
        current = try entries(account.id)
        #expect(current.count == 4)
        #expect(current[3].name == "Delta once-off")
        #expect(current[3].eligibleOccurrenceDates.map(\.iso8601) == ["2027-01-15"])

        var editDraft = CommitmentDraft()
        editDraft.name = "Delta once-off"
        editDraft.categoryID = category.id
        editDraft.kind = .onceOff
        editDraft.onceOffDueDate = try date("2027-02-05")
        try CommitmentManagement.updateCommitment(
            id: delta.id,
            with: try #require(CommitmentDraftValidation.validated(editDraft)),
            in: context
        )
        _ = try MonthlyAccountStore.begin(period: period, in: context)
        current = try entries(account.id)
        #expect(current.map(\.name) == ["Alpha weekly", "Bravo weekly", "Charlie once-off"])

        let february = try AccountingCalendarEngine.period(containing: date("2027-02-10"), accountingDay: 1)
        let februaryAccount = try #require(try MonthlyAccountStore.begin(period: february, in: context))
        let februaryEntries = try MonthlyAccountStore.walkthroughEntries(
            for: februaryAccount.id,
            sort: .alphabetical,
            in: context
        )
        // February holds the moved once-off plus the still-active weekly Alpha.
        #expect(februaryEntries.count == 2)
        let moved = try #require(februaryEntries.first { $0.commitmentID == delta.id })
        #expect(moved.answer == nil)
        #expect(moved.eligibleOccurrenceDates.map(\.iso8601) == ["2027-02-05"])
    }

}

