import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Account

@MainActor
struct DueReminderActionTests {
    // MARK: Fixtures

    private func makeContainer() throws -> ModelContainer {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container
    }

    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func amount(_ value: String, _ currencyCode: String = "ZAR") throws -> DecimalAmount {
        try DecimalAmount(value: value, currencyCode: currencyCode)
    }

    private func period(containing iso8601: String, accountingDay: Int = 1) throws -> AccountingPeriod {
        try AccountingCalendarEngine.period(containing: date(iso8601), accountingDay: accountingDay)
    }

    private func category(_ context: ModelContext, _ label: String) throws -> FinancialCategoryRecord {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return try #require(try FinancialCategoryManagement.category(matchingImportedLabel: label, in: context))
    }

    private func starterCategory(_ context: ModelContext) throws -> CategoryRecord {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        return try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
    }

    @discardableResult
    private func commitment(
        _ context: ModelContext,
        name: String = "Rent",
        firstDue: String = "2026-01-01",
        amountText: String = "1000.00",
        currencyCode: String = "ZAR"
    ) throws -> CommitmentRecord {
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = try starterCategory(context).id
        draft.kind = .recurring
        draft.recurringFirstDueDate = try date(firstDue)
        draft.recurringActivationDate = try date(firstDue)
        draft.recurringFrequency = .monthly
        draft.amountText = amountText
        draft.currencyCode = currencyCode
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let record = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
        try context.save()
        return record
    }

    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "DueReminderActionTests.\(UUID().uuidString)"))
    }

    @Test func paidRecordsOnceAndASecondTapAddsNothing() throws {
        let context = try makeContainer().mainContext
        let record = try commitment(context)
        let day = try date("2026-01-01")
        let store = try defaults()
        let first = DueReminderActionPerformer.perform(.paid, commitmentID: record.id, date: day, accountingDay: 1, today: day, defaults: store, in: context)
        let second = DueReminderActionPerformer.perform(.paid, commitmentID: record.id, date: day, accountingDay: 1, today: day, defaults: store, in: context)
        #expect(first == .recorded)
        #expect(second == .alreadyAnswered)
        #expect(try context.fetch(FetchDescriptor<TransactionRecord>()).count == 1)
    }

    @Test func skipStoresAOneDayPause() throws {
        let context = try makeContainer().mainContext
        let record = try commitment(context)
        let day = try date("2026-01-01")
        let outcome = DueReminderActionPerformer.perform(.skip, commitmentID: record.id, date: day, accountingDay: 1, today: day, defaults: try defaults(), in: context)
        #expect(outcome == .skipped)
        #expect(try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>()).count == 1)
    }

    @Test func remindTomorrowSurvivesASyncAndWritesNoRecord() throws {
        let context = try makeContainer().mainContext
        let record = try commitment(context)
        let day = try date("2026-01-01")
        let next = try date("2026-01-02")
        let store = try defaults()
        let outcome = DueReminderActionPerformer.perform(.remindTomorrow, commitmentID: record.id, date: day, accountingDay: 1, today: day, defaults: store, in: context)
        #expect(outcome == .snoozed(next))
        let candidates = DueReminderSnoozes.apply(to: [], today: day, accountingDay: 1, defaults: store, in: context)
        #expect(candidates.map(\.date) == [next])
        #expect(candidates.first?.occurrenceDate == day)
        #expect(try context.fetch(FetchDescriptor<TransactionRecord>()).isEmpty)
    }

    @Test func paidWritesNothingOnceThePeriodHasTurned() throws {
        let context = try makeContainer().mainContext
        let record = try commitment(context, firstDue: "2026-01-31")
        let outcome = DueReminderActionPerformer.perform(
            .paid, commitmentID: record.id, date: try date("2026-01-31"), accountingDay: 1,
            today: try date("2026-02-01"), defaults: try defaults(), in: context
        )
        guard case .refused = outcome else {
            Issue.record("Expected a refusal, got \(outcome)")
            return
        }
        #expect(try context.fetch(FetchDescriptor<TransactionRecord>()).isEmpty)
    }

    @Test func appLockStopsPaidAndSkipButNotRemindTomorrow() throws {
        let context = try makeContainer().mainContext
        let record = try commitment(context)
        let day = try date("2026-01-01")
        let store = try defaults()
        store.set(true, forKey: AppLockPreferences.enabledKey)
        for action in [DueReminderAction.paid, .skip] {
            let outcome = DueReminderActionPerformer.perform(action, commitmentID: record.id, date: day, accountingDay: 1, today: day, defaults: store, in: context)
            guard case .refused = outcome else {
                Issue.record("Expected a refusal, got \(outcome)")
                continue
            }
        }
        let later = DueReminderActionPerformer.perform(.remindTomorrow, commitmentID: record.id, date: day, accountingDay: 1, today: day, defaults: store, in: context)
        #expect(later == .snoozed(try date("2026-01-02")))
        #expect(try context.fetch(FetchDescriptor<TransactionRecord>()).isEmpty)
    }

    @Test func lateAndLockedRemindersOfferFewerActions() throws {
        var candidate = DueReminderCandidate(commitmentID: UUID(), commitmentName: "Rent", date: try date("2026-01-02"), amount: nil)
        #expect(DueReminderCategory.categoryIdentifier(for: candidate, appLockEnabled: false) == DueReminderCategory.identifier)
        #expect(DueReminderCategory.categoryIdentifier(for: candidate, appLockEnabled: true) == DueReminderCategory.lockedIdentifier)
        candidate.occurrenceDate = try date("2026-01-01")
        #expect(DueReminderCategory.categoryIdentifier(for: candidate, appLockEnabled: false) == DueReminderCategory.lateIdentifier)
        let skipTitles = DueReminderCategory.make()
            .filter { $0.identifier != DueReminderCategory.identifier }
            .flatMap(\.actions)
            .filter { $0.identifier == DueReminderAction.skip.rawValue }
        #expect(skipTitles.isEmpty)
    }
}
