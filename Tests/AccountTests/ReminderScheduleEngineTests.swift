import Foundation
import Testing
@testable import Account

/// Stage 3 (BL-06): reminder preferences and the deterministic scheduling rules for
/// the month-end reminder and the optional mid-month nudge.
struct ReminderScheduleEngineTests {
    private func freshDefaults() -> UserDefaults? {
        UserDefaults(suiteName: "ReminderScheduleEngineTests.\(UUID().uuidString)")
    }

    private func makePeriod(_ start: String, _ end: String) throws -> AccountingPeriod {
        try AccountingPeriod(startDate: CivilDate(iso8601: start), endDate: CivilDate(iso8601: end))
    }

    private func makePreferences(
        monthEndEnabled: Bool = true,
        time: LocalTimeOfDay? = nil,
        nudge: Bool = false
    ) -> ReminderPreferences {
        ReminderPreferences(
            monthEndEnabled: monthEndEnabled,
            monthEndTime: time,
            midMonthNudgeEnabled: nudge
        )
    }

    @Test
    func timeOfDayValidatesAndCanonicalizes() throws {
        let time = try LocalTimeOfDay(hour: 18, minute: 5)
        #expect(time.canonical == "18:05")
        #expect(LocalTimeOfDay(canonical: "18:05") == time)
        #expect(LocalTimeOfDay(canonical: "24:00") == nil)
        #expect(LocalTimeOfDay(canonical: "18:60") == nil)
        #expect(LocalTimeOfDay(canonical: "1805") == nil)
        #expect(throws: ReminderSchedulingError.invalidTimeOfDay) {
            try LocalTimeOfDay(hour: 24, minute: 0)
        }
    }

    @Test
    func preferencesDefaultOnWithNoTimeAndNudgeOff() throws {
        let defaults = try #require(freshDefaults())
        let preferences = ReminderPreferences.load(defaults: defaults)
        #expect(preferences.monthEndEnabled)
        #expect(preferences.monthEndTime == nil)
        #expect(!preferences.midMonthNudgeEnabled)
    }

    @Test
    func preferencesRoundTripThroughUserDefaults() throws {
        let defaults = try #require(freshDefaults())
        let time = try LocalTimeOfDay(hour: 19, minute: 30)
        let stored = ReminderPreferences(monthEndEnabled: false, monthEndTime: time, midMonthNudgeEnabled: true)
        stored.save(to: defaults)

        let loaded = ReminderPreferences.load(defaults: defaults)
        #expect(loaded == stored)
    }

    @Test
    func corruptStoredTimeLoadsAsUnset() throws {
        let defaults = try #require(freshDefaults())
        defaults.set("not-a-time", forKey: ReminderPreferences.monthEndTimeKey)
        let loaded = ReminderPreferences.load(defaults: defaults)
        #expect(loaded.monthEndEnabled)
        #expect(loaded.monthEndTime == nil)
    }

    @Test
    func monthEndSchedulesOnTheLastDayOfThePeriod() throws {
        let period = try makePeriod("2026-01-01", "2026-01-31")
        let time = try LocalTimeOfDay(hour: 18, minute: 0)
        let decision = ReminderScheduleEngine.monthEndDecision(
            period: period,
            eligibleCommitmentCount: 3,
            preferences: makePreferences(time: time),
            permission: .granted
        )
        #expect(decision == .scheduled(try CivilDate(iso8601: "2026-01-31")))
    }

    @Test
    func monthEndSkipsWhenPreferenceOff() throws {
        let period = try makePeriod("2026-01-01", "2026-01-31")
        let time = try LocalTimeOfDay(hour: 18, minute: 0)
        let decision = ReminderScheduleEngine.monthEndDecision(
            period: period,
            eligibleCommitmentCount: 3,
            preferences: makePreferences(monthEndEnabled: false, time: time),
            permission: .granted
        )
        #expect(decision == .skipped(.preferenceOff))
    }

    @Test
    func monthEndSkipsWhenNoTimeChosen() throws {
        let period = try makePeriod("2026-01-01", "2026-01-31")
        let decision = ReminderScheduleEngine.monthEndDecision(
            period: period,
            eligibleCommitmentCount: 3,
            preferences: makePreferences(),
            permission: .granted
        )
        #expect(decision == .skipped(.noReminderTimeChosen))
    }

    @Test
    func monthEndSkipsWhenPermissionNotGranted() throws {
        let period = try makePeriod("2026-01-01", "2026-01-31")
        let time = try LocalTimeOfDay(hour: 18, minute: 0)
        for permission in [NotificationPermissionState.notDetermined, .denied] {
            let decision = ReminderScheduleEngine.monthEndDecision(
                period: period,
                eligibleCommitmentCount: 3,
                preferences: makePreferences(time: time),
                permission: permission
            )
            #expect(decision == .skipped(.permissionUnavailable))
        }
    }

    @Test
    func monthEndSkipsForAnEmptyPeriod() throws {
        let period = try makePeriod("2026-01-01", "2026-01-31")
        let time = try LocalTimeOfDay(hour: 18, minute: 0)
        let decision = ReminderScheduleEngine.monthEndDecision(
            period: period,
            eligibleCommitmentCount: 0,
            preferences: makePreferences(time: time),
            permission: .granted
        )
        #expect(decision == .skipped(.emptyPeriod))
    }

    @Test
    func monthEndFollowsTheAccountingDayBoundary() throws {
        let january = try CivilDate(iso8601: "2026-01-10")
        let period = try AccountingCalendarEngine.period(containing: january, accountingDay: 25)
        let time = try LocalTimeOfDay(hour: 9, minute: 0)
        let decision = ReminderScheduleEngine.monthEndDecision(
            period: period,
            eligibleCommitmentCount: 1,
            preferences: makePreferences(time: time),
            permission: .granted
        )
        #expect(decision == .scheduled(period.endDate))
        #expect(period.endDate == (try CivilDate(iso8601: "2026-01-24")))
    }

    @Test
    func midMonthNudgeIsOffByDefault() throws {
        let period = try makePeriod("2026-01-01", "2026-01-31")
        let time = try LocalTimeOfDay(hour: 18, minute: 0)
        let decision = ReminderScheduleEngine.midMonthNudgeDecision(
            period: period,
            eligibleCommitmentCount: 3,
            preferences: makePreferences(time: time),
            permission: .granted
        )
        #expect(decision == .skipped(.preferenceOff))
    }

    @Test
    func midMonthNudgeSchedulesAtThePeriodMidpoint() throws {
        let period = try makePeriod("2026-01-01", "2026-01-31")
        let time = try LocalTimeOfDay(hour: 18, minute: 0)
        let decision = ReminderScheduleEngine.midMonthNudgeDecision(
            period: period,
            eligibleCommitmentCount: 3,
            preferences: makePreferences(time: time, nudge: true),
            permission: .granted
        )
        #expect(decision == .scheduled(try CivilDate(iso8601: "2026-01-16")))
    }

    @Test
    func dayNumberRoundTripsAcrossLeapAndCommonYears() throws {
        let samples = [
            "0001-01-01", "2024-02-28", "2024-02-29", "2024-03-01",
            "2026-01-01", "2026-01-31", "2026-12-31", "2100-03-01", "9999-12-31"
        ]
        for sample in samples {
            let date = try CivilDate(iso8601: sample)
            let reconstructed = ReminderScheduleEngine.civilDate(
                fromDayNumber: ReminderScheduleEngine.dayNumber(of: date)
            )
            #expect(reconstructed == date)
        }
    }

    @Test
    func midpointOfAFebruaryPeriodStaysInsideThePeriod() throws {
        let period = try makePeriod("2024-01-25", "2024-02-24")
        let mid = ReminderScheduleEngine.midPeriodDate(of: period)
        #expect(period.startDate <= mid)
        #expect(mid <= period.endDate)
        #expect(mid == (try CivilDate(iso8601: "2024-02-09")))
    }
}
