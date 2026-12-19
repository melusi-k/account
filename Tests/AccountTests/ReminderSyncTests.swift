import Foundation
import SwiftData
import Testing
@testable import Account

/// Stage 3 (BL-06): applying scheduling decisions to the notification scheduler, and
/// the coordinator that recomputes those decisions from live preferences, permission
/// and eligibility.
struct ReminderSyncTests {
    enum RecordedCall: Equatable {
        case removeAll
        case monthEnd(String, String)
        case nudge(String, String)
    }

    actor FakeScheduler: NotificationScheduling {
        var authorization: NotificationPermissionState = .granted
        private(set) var calls: [RecordedCall] = []

        func setAuthorization(_ newValue: NotificationPermissionState) {
            authorization = newValue
        }

        func authorizationState() async -> NotificationPermissionState { authorization }
        func requestAuthorization() async -> NotificationPermissionState { authorization }

        func scheduleMonthEndReminder(on date: CivilDate, at time: LocalTimeOfDay) async throws {
            calls.append(.monthEnd(date.iso8601, time.canonical))
        }

        func scheduleMidMonthNudge(on date: CivilDate, at time: LocalTimeOfDay) async throws {
            calls.append(.nudge(date.iso8601, time.canonical))
        }

        func removePendingReminders() async {
            calls.append(.removeAll)
        }

        func scheduleDueReminder(_ candidate: DueReminderCandidate, at time: LocalTimeOfDay) async throws {}

        func removeDueReminders() async {}

        func scheduleWeeklyDigest(_ message: WeeklyDigestMessage, on date: CivilDate, at time: LocalTimeOfDay) async throws {}
        func removeWeeklyDigest() async {}
    }

    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    private func freshDefaults() -> UserDefaults? {
        UserDefaults(suiteName: "ReminderSyncTests.\(UUID().uuidString)")
    }

    @MainActor
    @Test
    func scheduledDecisionsRebuildPendingReminders() async throws {
        let scheduler = FakeScheduler()
        let time = try LocalTimeOfDay(hour: 18, minute: 0)
        try await ReminderSync.synchronize(
            monthEnd: .scheduled(CivilDate(iso8601: "2026-01-31")),
            midMonth: .scheduled(CivilDate(iso8601: "2026-01-16")),
            time: time,
            scheduler: scheduler
        )
        let calls = await scheduler.calls
        #expect(calls == [
            .removeAll,
            .monthEnd("2026-01-31", "18:00"),
            .nudge("2026-01-16", "18:00")
        ])
    }

    @MainActor
    @Test
    func skippedDecisionsClearPendingRemindersWithoutScheduling() async throws {
        let scheduler = FakeScheduler()
        let time = try LocalTimeOfDay(hour: 18, minute: 0)
        try await ReminderSync.synchronize(
            monthEnd: .skipped(.emptyPeriod),
            midMonth: .skipped(.preferenceOff),
            time: time,
            scheduler: scheduler
        )
        let calls = await scheduler.calls
        #expect(calls == [.removeAll])
    }

    @MainActor
    @Test
    func aScheduledDecisionWithoutATimeSchedulesNothing() async throws {
        let scheduler = FakeScheduler()
        try await ReminderSync.synchronize(
            monthEnd: .scheduled(CivilDate(iso8601: "2026-01-31")),
            midMonth: .skipped(.preferenceOff),
            time: nil,
            scheduler: scheduler
        )
        let calls = await scheduler.calls
        #expect(calls == [.removeAll])
    }

    @MainActor
    @Test
    func coordinatorSchedulesTheMonthEndReminderForAnEligiblePeriod() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let category = try #require(
            try context.fetch(FetchDescriptor<CategoryRecord>()).first
        )

        let today = CivilDate.today()
        var draft = CommitmentDraft()
        draft.name = "Rent"
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = today
        draft.amountText = "100"
        draft.currencyCode = "ZAR"
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)

        let defaults = try #require(freshDefaults())
        let time = try LocalTimeOfDay(hour: 18, minute: 0)
        ReminderPreferences(
            monthEndEnabled: true,
            monthEndTime: time,
            midMonthNudgeEnabled: false
        ).save(to: defaults)

        let scheduler = FakeScheduler()
        await ReminderCoordinator.synchronizeReminders(
            in: context,
            scheduler: scheduler,
            defaults: defaults,
            today: today
        )

        let period = try AccountingCalendarEngine.period(containing: today, accountingDay: 1)
        let calls = await scheduler.calls
        #expect(calls == [.removeAll, .monthEnd(period.endDate.iso8601, "18:00")])
    }

    @MainActor
    @Test
    func coordinatorSchedulesNothingForAnEmptyStore() async throws {
        let container = try makeContainer()
        let context = container.mainContext

        let defaults = try #require(freshDefaults())
        let time = try LocalTimeOfDay(hour: 18, minute: 0)
        ReminderPreferences(
            monthEndEnabled: true,
            monthEndTime: time,
            midMonthNudgeEnabled: false
        ).save(to: defaults)

        let scheduler = FakeScheduler()
        await ReminderCoordinator.synchronizeReminders(
            in: context,
            scheduler: scheduler,
            defaults: defaults,
            today: CivilDate.today()
        )
        let calls = await scheduler.calls
        #expect(calls == [.removeAll])
    }

    @MainActor
    @Test
    func coordinatorSchedulesNothingWhenPermissionIsDenied() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let category = try #require(
            try context.fetch(FetchDescriptor<CategoryRecord>()).first
        )

        let today = CivilDate.today()
        var draft = CommitmentDraft()
        draft.name = "Rent"
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = today
        draft.amountText = "100"
        draft.currencyCode = "ZAR"
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)

        let defaults = try #require(freshDefaults())
        let time = try LocalTimeOfDay(hour: 18, minute: 0)
        ReminderPreferences(
            monthEndEnabled: true,
            monthEndTime: time,
            midMonthNudgeEnabled: false
        ).save(to: defaults)

        let scheduler = FakeScheduler()
        await scheduler.setAuthorization(.denied)
        await ReminderCoordinator.synchronizeReminders(
            in: context,
            scheduler: scheduler,
            defaults: defaults,
            today: today
        )
        let calls = await scheduler.calls
        #expect(calls == [.removeAll])
    }
}
