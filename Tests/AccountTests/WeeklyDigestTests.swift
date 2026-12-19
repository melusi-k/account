import Foundation
import SwiftData
import Testing
@testable import Account

/// #159: the weekly digest. It says three things and nothing else, it stays silent on a week with
/// nothing to say, and it never schedules without the in-app preference, a chosen weekday and time,
/// and permission.
@MainActor
struct WeeklyDigestTests {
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

    private func time(_ canonical: String) throws -> LocalTimeOfDay {
        try #require(LocalTimeOfDay(canonical: canonical))
    }

    private func preferences(
        enabled: Bool = true,
        time: String? = "07:30",
        weekday: Int = 6
    ) throws -> ReminderPreferences {
        ReminderPreferences(
            monthEndEnabled: true,
            monthEndTime: try self.time("18:00"),
            midMonthNudgeEnabled: false,
            weeklyDigestEnabled: enabled,
            weeklyDigestTime: try time.map { try self.time($0) },
            weeklyDigestWeekday: weekday
        )
    }

    @discardableResult
    private func commitment(
        _ context: ModelContext,
        name: String = "Rent",
        firstDue: String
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
        draft.amountText = "1000.00"
        draft.currencyCode = "ZAR"
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let record = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
        try context.save()
        return record
    }

    private func figures(_ context: ModelContext, today: String) throws -> WeeklyDigestFigures {
        try WeeklyDigestReader.gather(in: context, from: try date(today), accountingDay: 1)
    }

    // MARK: The body

    /// The body states exactly the three things the issue names, in that order, and nothing else: no
    /// verdict, no encouragement, no wording that judges.
    @Test func theBodyStatesDueBehindAndUnallocated() {
        let figures = WeeklyDigestFigures(
            dueCount: 2,
            behindCount: 1,
            unallocated: ["ZAR": Decimal(1250)]
        )
        let message = WeeklyDigestEngine.message(for: figures)
        #expect(message.body == "2 due in the next seven days; 1 behind; ZAR 1250.00 unallocated this period.")
        #expect(message.title == "This week in account")
        #expect(message.destination == .commitments)
    }

    /// A week whose only figure is unallocated income says that and opens the budget.
    @Test func theBodyStatesUnallocatedIncomeAlone() {
        let figures = WeeklyDigestFigures(dueCount: 0, behindCount: 0, unallocated: ["ZAR": Decimal(480)])
        let message = WeeklyDigestEngine.message(for: figures)
        #expect(message.body == "ZAR 480.00 unallocated this period.")
        #expect(message.destination == .budget)
    }

    /// A week with nothing due, nothing behind and nothing unallocated sends nothing at all rather
    /// than a message of zeroes.
    @Test func aWeekWithNothingToSaySendsNothing() throws {
        let decision = WeeklyDigestEngine.decision(
            figures: .nothing,
            preferences: try preferences(),
            permission: .granted,
            today: try date("2026-12-19")
        )
        #expect(decision == .skipped(.nothingToSay))
    }

    // MARK: Which occurrences count

    /// An occurrence whose date has passed with nothing recorded is behind; one still ahead is due.
    @Test func aPassedOccurrenceIsBehindAndAnUpcomingOneIsDue() throws {
        let context = try makeContainer().mainContext
        try commitment(context, name: "Rent", firstDue: "2026-03-01")
        try commitment(context, name: "Insurance", firstDue: "2026-03-18")

        let week = try figures(context, today: "2026-03-15")
        #expect(week.behindCount == 1)
        #expect(week.dueCount == 1)
    }

    /// An occurrence already paid is neither behind nor due: the money is recorded, so there is
    /// nothing left to say about it.
    @Test func aPaidOccurrenceIsNeitherBehindNorDue() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context, firstDue: "2026-03-01")
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        let housing = try #require(
            try FinancialCategoryManagement.category(matchingImportedLabel: "Housing", in: context)
        )
        _ = try CommitmentManagement.recordOccurrencePayment(
            commitmentID: rent.id,
            occurrenceOn: try date("2026-03-01"),
            amount: nil,
            financialCategoryID: housing.id,
            paidOn: try date("2026-03-01"),
            accountingDay: 1,
            in: context
        )

        let week = try figures(context, today: "2026-03-15")
        #expect(week.behindCount == 0)
        #expect(week.dueCount == 0)
    }

    /// A skipped occurrence leaves the schedule, so it is neither behind nor due.
    @Test func aSkippedOccurrenceIsNeitherBehindNorDue() throws {
        let context = try makeContainer().mainContext
        let insurance = try commitment(context, firstDue: "2026-03-18")
        try CommitmentManagement.skipOccurrence(
            commitmentID: insurance.id,
            on: try date("2026-03-18"),
            today: try date("2026-03-15"),
            in: context
        )

        let week = try figures(context, today: "2026-03-15")
        #expect(week.dueCount == 0)
        #expect(week.behindCount == 0)
    }

    /// A paused commitment contributes no dates at all, so nothing of it is due or behind.
    @Test func aPausedCommitmentIsNeitherBehindNorDue() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context, firstDue: "2026-03-01")
        try CommitmentManagement.pauseCommitment(
            id: rent.id,
            from: try date("2026-03-01"),
            in: context
        )

        let week = try figures(context, today: "2026-03-15")
        #expect(week.behindCount == 0)
        #expect(week.dueCount == 0)
    }

    /// An occurrence beyond the next seven days is not counted yet: the digest is about this week.
    @Test func anOccurrenceBeyondSevenDaysIsNotDueThisWeek() throws {
        let context = try makeContainer().mainContext
        try commitment(context, firstDue: "2026-03-30")

        let week = try figures(context, today: "2026-03-15")
        #expect(week.dueCount == 0)
        #expect(week.behindCount == 0)
    }

    // MARK: When it is scheduled

    /// Monday is 1 and Sunday is 7, and the digest lands on the next chosen weekday, today included.
    @Test func theDigestLandsOnTheChosenWeekday() throws {
        let saturday = try date("2026-12-19")
        #expect(WeeklyDigestEngine.weekday(of: saturday) == 6)
        #expect(WeeklyDigestEngine.nextDate(onOrAfter: saturday, weekday: 6) == saturday)
        #expect(WeeklyDigestEngine.nextDate(onOrAfter: saturday, weekday: 1) == (try date("2026-12-21")))
        #expect(WeeklyDigestEngine.nextDate(onOrAfter: try date("2026-12-20"), weekday: 6) == (try date("2026-12-26")))
    }

    /// Nothing is scheduled without the in-app preference, a chosen time and permission, and a denial
    /// is not allowed to change what the preference says.
    @Test func nothingIsScheduledWithoutThePreferenceTheTimeAndPermission() throws {
        let figures = WeeklyDigestFigures(dueCount: 1, behindCount: 0, unallocated: [:])
        let today = try date("2026-12-19")

        #expect(WeeklyDigestEngine.decision(
            figures: figures,
            preferences: try preferences(enabled: false),
            permission: .granted,
            today: today
        ) == .skipped(.preferenceOff))

        #expect(WeeklyDigestEngine.decision(
            figures: figures,
            preferences: try preferences(time: nil),
            permission: .granted,
            today: today
        ) == .skipped(.noReminderTimeChosen))

        let deniedPreferences = try preferences()
        #expect(WeeklyDigestEngine.decision(
            figures: figures,
            preferences: deniedPreferences,
            permission: .denied,
            today: today
        ) == .skipped(.permissionUnavailable))
        #expect(deniedPreferences.weeklyDigestEnabled)
        #expect(deniedPreferences.weeklyDigestTime?.canonical == "07:30")

        let scheduled = WeeklyDigestEngine.decision(
            figures: figures,
            preferences: try preferences(),
            permission: .granted,
            today: today
        )
        #expect(scheduled == .schedule(
            WeeklyDigestMessage(
                title: "This week in account",
                body: "1 due in the next seven days.",
                destination: .commitments
            ),
            on: today
        ))
    }

    /// The digest is rebuilt as one notification: the pending one is removed before this week's is
    /// scheduled, so a week that now has nothing to say cannot leave last week's message behind.
    @Test func theDigestIsRebuiltAsOneNotification() async throws {
        let scheduler = RecordingScheduler()
        try await ReminderSync.synchronizeWeekly(
            .skipped(.nothingToSay),
            time: try time("07:30"),
            scheduler: scheduler
        )
        #expect(await scheduler.calls == [.removed])

        let message = WeeklyDigestEngine.message(
            for: WeeklyDigestFigures(dueCount: 1, behindCount: 0, unallocated: [:])
        )
        try await ReminderSync.synchronizeWeekly(
            .schedule(message, on: try date("2026-12-19")),
            time: try time("07:30"),
            scheduler: scheduler
        )
        #expect(await scheduler.calls == [.removed, .removed, .scheduled("2026-12-19", "07:30")])
    }

    /// A scheduler that records only what the weekly digest asked of it.
    actor RecordingScheduler: NotificationScheduling {
        enum Call: Equatable {
            case removed
            case scheduled(String, String)
        }

        private(set) var calls: [Call] = []

        func authorizationState() async -> NotificationPermissionState { .granted }
        func requestAuthorization() async -> NotificationPermissionState { .granted }
        func scheduleMonthEndReminder(on date: CivilDate, at time: LocalTimeOfDay) async throws {}
        func scheduleMidMonthNudge(on date: CivilDate, at time: LocalTimeOfDay) async throws {}
        func removePendingReminders() async {}
        func scheduleDueReminder(_ candidate: DueReminderCandidate, at time: LocalTimeOfDay) async throws {}
        func removeDueReminders() async {}
        func removeWeeklyDigest() async { calls.append(.removed) }

        func scheduleWeeklyDigest(_ message: WeeklyDigestMessage, on date: CivilDate, at time: LocalTimeOfDay) async throws {
            calls.append(.scheduled(date.iso8601, time.canonical))
        }
    }

    /// The preference defaults are off, with no time stored, so a person who never turns it on is
    /// never sent one.
    @Test func thePreferenceIsOffUntilEnabled() throws {
        let suite = try #require(UserDefaults(suiteName: "WeeklyDigestTests.\(UUID().uuidString)"))
        let loaded = ReminderPreferences.load(defaults: suite)
        #expect(loaded.weeklyDigestEnabled == false)
        #expect(loaded.weeklyDigestTime == nil)
        #expect(loaded.weeklyDigestWeekday == 1)
    }
}
