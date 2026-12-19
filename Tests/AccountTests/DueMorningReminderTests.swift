import Foundation
import SwiftData
import Testing
@testable import Account

/// #158: the reminder on the morning an occurrence is due. It follows the app's existing reminder
/// rules: nothing without the in-app preference, a chosen time and iOS permission, and only for an
/// occurrence that is actually due.
@MainActor
struct DueMorningReminderTests {
    // MARK: A scheduler that records what it was asked to do

    enum RecordedCall: Equatable {
        case removeDue
        case due(String, String)
    }

    actor FakeScheduler: NotificationScheduling {
        var authorization: NotificationPermissionState = .granted
        private(set) var calls: [RecordedCall] = []

        func setAuthorization(_ newValue: NotificationPermissionState) {
            authorization = newValue
        }

        func authorizationState() async -> NotificationPermissionState { authorization }
        func requestAuthorization() async -> NotificationPermissionState { authorization }

        func scheduleMonthEndReminder(on date: CivilDate, at time: LocalTimeOfDay) async throws {}
        func scheduleMidMonthNudge(on date: CivilDate, at time: LocalTimeOfDay) async throws {}
        func removePendingReminders() async {}

        func scheduleDueReminder(_ candidate: DueReminderCandidate, at time: LocalTimeOfDay) async throws {
            calls.append(.due(candidate.id, time.canonical))
        }

        func removeDueReminders() async {
            calls.append(.removeDue)
        }

        func scheduleWeeklyDigest(_ message: WeeklyDigestMessage, on date: CivilDate, at time: LocalTimeOfDay) async throws {}
        func removeWeeklyDigest() async {}
    }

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

    private func freshDefaults() -> UserDefaults? {
        UserDefaults(suiteName: "DueMorningReminderTests.\(UUID().uuidString)")
    }

    @discardableResult
    private func commitment(
        _ context: ModelContext,
        name: String = "Rent",
        firstDue: String = "2026-01-01",
        amountText: String = "1000.00"
    ) throws -> CommitmentRecord {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let starter = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = starter.id
        draft.kind = .recurring
        draft.recurringFirstDueDate = try date(firstDue)
        draft.recurringActivationDate = try date(firstDue)
        draft.recurringFrequency = .monthly
        draft.amountText = amountText
        draft.currencyCode = "ZAR"
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let record = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
        try context.save()
        return record
    }

    private func candidates(_ context: ModelContext, from today: String) throws -> [DueReminderCandidate] {
        try DueReminderCandidates.gather(in: context, from: try date(today), accountingDay: 1)
    }

    // MARK: Which occurrences raise a reminder

    /// An occurrence that is due and still open raises one, on its own morning. The next occurrences
    /// in the horizon are gathered with it, so a reminder exists before the day arrives.
    @Test func anOpenDueOccurrenceRaisesAReminder() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context)

        let firstDay = try date("2026-01-01")
        let found = try candidates(context, from: "2026-01-01")
        #expect(found.first?.date == firstDay)
        #expect(found.first?.commitmentName == "Rent")
        #expect(found.first?.amountText == "ZAR 1000")
        #expect(found.allSatisfy { $0.commitmentID == rent.id })
        #expect(found.allSatisfy { $0.date >= firstDay })
    }

    /// An occurrence already covered by a payment raises none: the money is answered.
    @Test func aPaidOccurrenceRaisesNoReminder() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context)
        let offer = try #require(try CommitmentCapture.offers(
            commitments: [rent],
            accountingDay: 1,
            today: try date("2026-01-01"),
            in: context
        )[rent.id])
        _ = CommitmentCapture.capture(
            .paid,
            offer: offer,
            accountingDay: 1,
            today: try date("2026-01-01"),
            in: context
        )

        let firstDay = try date("2026-01-01")
        let found = try candidates(context, from: "2026-01-01")
        #expect(!found.contains { $0.date == firstDay })
    }

    /// A skipped occurrence raises none: it has left the schedule.
    @Test func aSkippedOccurrenceRaisesNoReminder() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context)
        let offer = try #require(try CommitmentCapture.offers(
            commitments: [rent],
            accountingDay: 1,
            today: try date("2026-01-01"),
            in: context
        )[rent.id])
        _ = CommitmentCapture.capture(
            .skipped,
            offer: offer,
            accountingDay: 1,
            today: try date("2026-01-01"),
            in: context
        )

        let firstDay = try date("2026-01-01")
        let found = try candidates(context, from: "2026-01-01")
        #expect(!found.contains { $0.date == firstDay })
    }

    /// A paused commitment raises none: a pause removes its dates from the schedule.
    @Test func aPausedCommitmentRaisesNoReminder() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context)
        try CommitmentManagement.pauseCommitment(id: rent.id, from: try date("2026-01-01"), in: context)

        #expect(try candidates(context, from: "2026-01-01").isEmpty)
    }

    /// An ended commitment raises none.
    @Test func anEndedCommitmentRaisesNoReminder() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context)
        try CommitmentManagement.endCommitment(
            id: rent.id,
            effectiveEndDate: try date("2025-12-31"),
            in: context
        )

        #expect(try candidates(context, from: "2026-01-01").isEmpty)
    }

    // MARK: The rules around it

    /// The reminder needs the preference on, a time the person picked, and permission.
    @Test func theDecisionNeedsThePreferenceATimeAndPermission() throws {
        let time = try LocalTimeOfDay(hour: 8, minute: 0)
        let candidate = DueReminderCandidate(
            commitmentID: UUID(),
            commitmentName: "Rent",
            date: try date("2026-01-01"),
            amount: nil
        )
        let on = ReminderPreferences(
            monthEndEnabled: true,
            monthEndTime: nil,
            midMonthNudgeEnabled: false,
            dueMorningEnabled: true,
            dueMorningTime: time
        )
        #expect(DueReminderEngine.decision(
            candidates: [candidate],
            preferences: on,
            permission: .granted
        ) == .schedule([candidate]))

        let off = ReminderPreferences(
            monthEndEnabled: true,
            monthEndTime: nil,
            midMonthNudgeEnabled: false
        )
        #expect(DueReminderEngine.decision(
            candidates: [candidate],
            preferences: off,
            permission: .granted
        ) == .skipped(.preferenceOff))

        let noTime = ReminderPreferences(
            monthEndEnabled: true,
            monthEndTime: nil,
            midMonthNudgeEnabled: false,
            dueMorningEnabled: true,
            dueMorningTime: nil
        )
        #expect(DueReminderEngine.decision(
            candidates: [candidate],
            preferences: noTime,
            permission: .granted
        ) == .skipped(.noReminderTimeChosen))

        #expect(DueReminderEngine.decision(
            candidates: [candidate],
            preferences: on,
            permission: .denied
        ) == .skipped(.permissionUnavailable))

        #expect(DueReminderEngine.decision(
            candidates: [],
            preferences: on,
            permission: .granted
        ) == .skipped(.noOccurrenceDue))
    }

    /// A denied permission schedules nothing and never changes what the person stored.
    @Test func aDeniedPermissionNeverChangesTheStoredPreference() async throws {
        let context = try makeContainer().mainContext
        _ = try commitment(context)
        let defaults = try #require(freshDefaults())
        let time = try LocalTimeOfDay(hour: 8, minute: 0)
        ReminderPreferences(
            monthEndEnabled: true,
            monthEndTime: nil,
            midMonthNudgeEnabled: false,
            dueMorningEnabled: true,
            dueMorningTime: time
        ).save(to: defaults)

        let scheduler = FakeScheduler()
        await scheduler.setAuthorization(.denied)
        await ReminderCoordinator.synchronizeReminders(
            in: context,
            scheduler: scheduler,
            defaults: defaults,
            today: try date("2026-01-01")
        )

        let deniedCalls = await scheduler.calls
        #expect(deniedCalls == [.removeDue])
        let stored = ReminderPreferences.load(defaults: defaults)
        #expect(stored.dueMorningEnabled)
        #expect(stored.dueMorningTime == time)
    }

    /// Rebuilding removes the pending due set first, so a paid or skipped occurrence cannot leave a
    /// reminder behind, and schedules each open one at the chosen time.
    @Test func rebuildingRemovesThePendingSetThenSchedulesEachOccurrence() async throws {
        let context = try makeContainer().mainContext
        _ = try commitment(context)
        let defaults = try #require(freshDefaults())
        let time = try LocalTimeOfDay(hour: 8, minute: 0)
        ReminderPreferences(
            monthEndEnabled: true,
            monthEndTime: nil,
            midMonthNudgeEnabled: false,
            dueMorningEnabled: true,
            dueMorningTime: time
        ).save(to: defaults)

        let scheduler = FakeScheduler()
        await ReminderCoordinator.synchronizeReminders(
            in: context,
            scheduler: scheduler,
            defaults: defaults,
            today: try date("2026-01-01")
        )

        let calls = await scheduler.calls
        #expect(calls.first == .removeDue)
        #expect(calls.contains { call in
            if case .due(_, let at) = call { return at == "08:00" }
            return false
        })
    }
}
