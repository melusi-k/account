import Foundation
import Testing
@testable import Account

/// #284 — the first-week setup checklist's decisions, exercised without a view or a store.
///
/// Each test names the contract rule it covers. The checklist is allowed to show the wrong thing only
/// if one of these goes red first: enrollment, the seven-local-date window, the captured time zone, the
/// non-backwards clock, and the derived completion of all four tasks.
struct SetupChecklistTests {
    private let johannesburg = "Africa/Johannesburg"
    private let utc = "UTC"

    private func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int = 12,
        _ minute: Int = 0,
        in zone: String = "Africa/Johannesburg"
    ) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: zone))
        return try #require(
            calendar.date(from: DateComponents(
                year: year, month: month, day: day, hour: hour, minute: minute
            ))
        )
    }

    private func lifecycle(
        firstUse: Date,
        zone: String = "Africa/Johannesburg",
        lastObserved: Date? = nil,
        dismissedAt: Date? = nil,
        autoClosedAt: Date? = nil,
        expiredAt: Date? = nil,
        disposition: SetupChecklistLifecycle.Disposition = .enrolled
    ) -> SetupChecklistLifecycle {
        SetupChecklistLifecycle(
            disposition: disposition,
            firstUseAt: firstUse,
            timeZoneIdentifier: zone,
            lastObservedAt: lastObserved ?? firstUse,
            dismissedAt: dismissedAt,
            autoClosedAt: autoClosedAt,
            expiredAt: expiredAt
        )
    }

    private var completeInputs: SetupChecklistInputs {
        SetupChecklistInputs(
            commitments: [
                SetupChecklistCommitment(
                    kind: .recurring,
                    dueDateISO: "2026-12-01",
                    recurrenceFrequencyRawValue: "monthly",
                    recurrenceInterval: 1,
                    recurrenceAnchorISO: "2026-12-01"
                )
            ],
            dueMorningEnabled: true,
            dueMorningTime: try? LocalTimeOfDay(hour: 7, minute: 30),
            notificationPermissionGranted: true,
            householdAvailable: false
        )
    }

    // MARK: Enrollment (SETUP-05, SETUP-T01, SETUP-T02, SETUP-T03)

    @Test func aFreshInstallEnrollsOnItsFirstLaunch() throws {
        let now = try date(2026, 12, 20, 9)
        let record = SetupChecklist.enroll(
            existingLifecycle: nil,
            hasCompletedFirstLaunchSetup: false,
            commitmentCount: 0,
            now: now,
            timeZoneIdentifier: johannesburg
        )

        #expect(record.disposition == .enrolled)
        #expect(record.firstUseAt == now)
        #expect(record.lastObservedAt == now)
        #expect(record.timeZoneIdentifier == johannesburg)
    }

    @Test func anInstallThatFinishedFirstLaunchSetupIsNotEnrolled() throws {
        let now = try date(2026, 12, 20, 9)
        let record = SetupChecklist.enroll(
            existingLifecycle: nil,
            hasCompletedFirstLaunchSetup: true,
            commitmentCount: 0,
            now: now,
            timeZoneIdentifier: johannesburg
        )

        #expect(record.disposition == .notEnrolled)
    }

    @Test func restoredCommitmentDataWithNoLifecycleIsNotANewInstall() throws {
        let now = try date(2026, 12, 20, 9)
        let record = SetupChecklist.enroll(
            existingLifecycle: nil,
            hasCompletedFirstLaunchSetup: false,
            commitmentCount: 3,
            now: now,
            timeZoneIdentifier: johannesburg
        )

        #expect(record.disposition == .notEnrolled)
    }

    @Test func anEnrolledInstallKeepsItsFirstUseDateAndAdvancesOnlyForwards() throws {
        let firstUse = try date(2026, 12, 20, 9)
        let existing = lifecycle(firstUse: firstUse, lastObserved: try date(2026, 12, 21, 9))

        let later = SetupChecklist.enroll(
            existingLifecycle: existing,
            hasCompletedFirstLaunchSetup: false,
            commitmentCount: 0,
            now: try date(2026, 12, 22, 9),
            timeZoneIdentifier: johannesburg
        )
        #expect(later.firstUseAt == firstUse)
        #expect(later.lastObservedAt == (try date(2026, 12, 22, 9)))

        // A clock rollback cannot pull the observed time backwards.
        let earlier = SetupChecklist.enroll(
            existingLifecycle: later,
            hasCompletedFirstLaunchSetup: false,
            commitmentCount: 0,
            now: try date(2026, 12, 19, 9),
            timeZoneIdentifier: johannesburg
        )
        #expect(earlier.lastObservedAt == (try date(2026, 12, 22, 9)))
        #expect(earlier.firstUseAt == firstUse)
    }

    // MARK: The seven-local-date window (SETUP-02, SETUP-03, SETUP-T04 to SETUP-T06)

    @Test func sevenLocalDatesAreIncludedAndExpiryIsTheStartOfTheEighth() throws {
        let firstUse = try date(2026, 12, 20, 9)
        let record = lifecycle(firstUse: firstUse)

        #expect(SetupChecklist.expiryDate(for: record) == (try CivilDate(year: 2026, month: 12, day: 27)))
        #expect(SetupChecklist.hasExpired(record, now: try date(2026, 12, 26, 23, 59)) == false)
        #expect(SetupChecklist.hasExpired(record, now: try date(2026, 12, 27, 0, 1)) == true)
    }

    @Test func theWindowCrossesAMonthBoundaryByCalendarDate() throws {
        let record = lifecycle(firstUse: try date(2026, 12, 29, 8))

        #expect(SetupChecklist.expiryDate(for: record) == (try CivilDate(year: 2027, month: 1, day: 5)))
        #expect(SetupChecklist.hasExpired(record, now: try date(2027, 1, 4, 22)) == false)
        #expect(SetupChecklist.hasExpired(record, now: try date(2027, 1, 5, 0, 5)) == true)
    }

    @Test func theCapturedTimeZoneKeepsTheExpiryDateStable() throws {
        // 23:30 in Johannesburg is 21:30 UTC the same date, so both agree here. The point of the test is
        // that the expiry is computed from the captured zone, not the device's current one.
        let firstUse = try date(2026, 12, 20, 23, 30, in: johannesburg)
        let record = lifecycle(firstUse: firstUse, zone: johannesburg)

        #expect(SetupChecklist.expiryDate(for: record) == (try CivilDate(year: 2026, month: 12, day: 27)))

        // The same instant captured in UTC is still 20 December there, and still expires on the 27th.
        let utcRecord = lifecycle(firstUse: firstUse, zone: utc)
        #expect(SetupChecklist.expiryDate(for: utcRecord) == (try CivilDate(year: 2026, month: 12, day: 27)))

        // A first use at 00:30 Johannesburg on the 20th is still the 19th in UTC, so the two windows
        // differ by one date. Whichever zone was captured at first use is the one that counts.
        let earlyJohannesburg = try date(2026, 12, 20, 0, 30, in: johannesburg)
        #expect(SetupChecklist.expiryDate(for: lifecycle(firstUse: earlyJohannesburg, zone: johannesburg))
            == (try CivilDate(year: 2026, month: 12, day: 27)))
        #expect(SetupChecklist.expiryDate(for: lifecycle(firstUse: earlyJohannesburg, zone: utc))
            == (try CivilDate(year: 2026, month: 12, day: 26)))
    }

    @Test func aClockRollbackCannotExtendTheWindow() throws {
        let record = lifecycle(
            firstUse: try date(2026, 12, 20, 9),
            lastObserved: try date(2026, 12, 27, 9)
        )

        // The device now says it is the 22nd. Effective time stays on the 27th, so the window is over.
        #expect(SetupChecklist.effectiveNow(try date(2026, 12, 22, 9), lifecycle: record)
            == (try date(2026, 12, 27, 9)))
        #expect(SetupChecklist.hasExpired(record, now: try date(2026, 12, 22, 9)) == true)
    }

    // MARK: Derived task completion (SETUP-08, SETUP-09, SETUP-10, SETUP-T07 to SETUP-T10)

    @Test func noCommitmentsLeavesBothCommitmentTasksIncomplete() throws {
        let states = SetupChecklist.taskStates(inputs: SetupChecklistInputs())

        #expect(states.first { $0.task == .addCommitments }?.isComplete == false)
        #expect(states.first { $0.task == .setDueDays }?.isComplete == false)
    }

    @Test func anEndedCommitmentDoesNotCountAsOneHeld() throws {
        let ended = SetupChecklistCommitment(kind: .onceOff, dueDateISO: "2026-12-01", isEnded: true)
        let states = SetupChecklist.taskStates(inputs: SetupChecklistInputs(commitments: [ended]))

        #expect(states.first { $0.task == .addCommitments }?.isComplete == false)
        #expect(states.first { $0.task == .setDueDays }?.isComplete == false)
    }

    @Test func aSavedCommitmentWithAValidDueDateCompletesBothTasks() throws {
        let onceOff = SetupChecklistCommitment(kind: .onceOff, dueDateISO: "2026-12-24")
        let states = SetupChecklist.taskStates(inputs: SetupChecklistInputs(commitments: [onceOff]))

        #expect(states.first { $0.task == .addCommitments }?.isComplete == true)
        #expect(states.first { $0.task == .setDueDays }?.isComplete == true)
    }

    @Test func aMalformedDueDateLeavesTheDueDayTaskIncomplete() throws {
        let broken = SetupChecklistCommitment(kind: .onceOff, dueDateISO: "2026-02-30")
        let states = SetupChecklist.taskStates(inputs: SetupChecklistInputs(commitments: [broken]))

        #expect(states.first { $0.task == .addCommitments }?.isComplete == true)
        #expect(states.first { $0.task == .setDueDays }?.isComplete == false)
    }

    @Test func aRecurringCommitmentNeedsItsFrequencyAndAnchor() throws {
        let noFrequency = SetupChecklistCommitment(
            kind: .recurring,
            dueDateISO: "2026-12-01",
            recurrenceInterval: 1
        )
        #expect(SetupChecklist.isDueDayConfigured(noFrequency) == false)

        let zeroInterval = SetupChecklistCommitment(
            kind: .recurring,
            dueDateISO: "2026-12-01",
            recurrenceFrequencyRawValue: "monthly",
            recurrenceInterval: 0
        )
        #expect(SetupChecklist.isDueDayConfigured(zeroInterval) == false)

        let badAnchor = SetupChecklistCommitment(
            kind: .recurring,
            dueDateISO: "2026-12-01",
            recurrenceFrequencyRawValue: "weekly",
            recurrenceInterval: 1,
            recurrenceAnchorISO: "not-a-date"
        )
        #expect(SetupChecklist.isDueDayConfigured(badAnchor) == false)

        let complete = SetupChecklistCommitment(
            kind: .recurring,
            dueDateISO: "2026-12-01",
            recurrenceFrequencyRawValue: "fortnightly",
            recurrenceInterval: 1,
            recurrenceAnchorISO: "2026-12-01"
        )
        #expect(SetupChecklist.isDueDayConfigured(complete) == true)
    }

    @Test func theReminderTaskNeedsPreferenceTimeAndPermission() throws {
        let time = try LocalTimeOfDay(hour: 7, minute: 0)

        #expect(SetupChecklist.taskStates(inputs: SetupChecklistInputs(
            dueMorningEnabled: true,
            dueMorningTime: time,
            notificationPermissionGranted: false
        )).first { $0.task == .dueMorningReminder }?.isComplete == false)

        #expect(SetupChecklist.taskStates(inputs: SetupChecklistInputs(
            dueMorningEnabled: true,
            dueMorningTime: nil,
            notificationPermissionGranted: true
        )).first { $0.task == .dueMorningReminder }?.isComplete == false)

        #expect(SetupChecklist.taskStates(inputs: SetupChecklistInputs(
            dueMorningEnabled: false,
            dueMorningTime: time,
            notificationPermissionGranted: true
        )).first { $0.task == .dueMorningReminder }?.isComplete == false)

        #expect(SetupChecklist.taskStates(inputs: SetupChecklistInputs(
            dueMorningEnabled: true,
            dueMorningTime: time,
            notificationPermissionGranted: true
        )).first { $0.task == .dueMorningReminder }?.isComplete == true)
    }

    @Test func theHouseholdRowIsNotApplicableBeforeFIN15() throws {
        let states = SetupChecklist.taskStates(inputs: completeInputs)
        let household = try #require(states.first { $0.task == .household })

        #expect(household.isApplicable == false)
        #expect(household.isComplete == false)
        // SETUP-13: an unavailable household does not block closure.
        #expect(SetupChecklist.isComplete(states) == true)
    }

    @Test func theHouseholdRowCompletesOnlyForAnAuthorisedOwner() throws {
        var inputs = completeInputs
        inputs.householdAvailable = true
        inputs.householdOwnedByCurrentUser = false
        #expect(SetupChecklist.taskStates(inputs: inputs).first { $0.task == .household }?.isComplete == false)
        #expect(SetupChecklist.isComplete(SetupChecklist.taskStates(inputs: inputs)) == false)

        inputs.householdOwnedByCurrentUser = true
        #expect(SetupChecklist.taskStates(inputs: inputs).first { $0.task == .household }?.isComplete == true)
        #expect(SetupChecklist.isComplete(SetupChecklist.taskStates(inputs: inputs)) == true)
    }

    // MARK: Lifecycle state (SETUP-14 to SETUP-17, SETUP-T15 to SETUP-T17)

    @Test func completingEveryApplicableTaskReportsAutoClose() throws {
        let record = lifecycle(firstUse: try date(2026, 12, 20, 9))
        let state = SetupChecklist.state(
            lifecycle: record,
            now: try date(2026, 12, 21, 9),
            inputs: completeInputs
        )

        #expect(state == .autoClosed)
        #expect(SetupChecklist.isAutomaticallyVisible(state) == false)
    }

    @Test func anOpenWindowWithWorkLeftIsActive() throws {
        let record = lifecycle(firstUse: try date(2026, 12, 20, 9))
        let state = SetupChecklist.state(
            lifecycle: record,
            now: try date(2026, 12, 21, 9),
            inputs: SetupChecklistInputs()
        )

        #expect(state == .active)
        #expect(SetupChecklist.isAutomaticallyVisible(state) == true)
    }

    @Test func dismissalHidesWithoutCompletingAndReopenWins() throws {
        let firstUse = try date(2026, 12, 20, 9)
        let record = lifecycle(firstUse: firstUse, dismissedAt: try date(2026, 12, 21, 9))

        #expect(SetupChecklist.state(lifecycle: record, now: try date(2026, 12, 22, 9)) == .dismissed)
        #expect(SetupChecklist.state(
            lifecycle: record,
            now: try date(2026, 12, 22, 9),
            isReopened: true
        ) == .reopened)
        // Reopening changes nothing about the window.
        #expect(SetupChecklist.expiryDate(for: record) == (try CivilDate(year: 2026, month: 12, day: 27)))
    }

    @Test func expiryHidesTheAutomaticChecklistAndReopenStillWorks() throws {
        let record = lifecycle(firstUse: try date(2026, 12, 20, 9))

        #expect(SetupChecklist.state(lifecycle: record, now: try date(2026, 12, 28, 9)) == .expired)
        #expect(SetupChecklist.state(
            lifecycle: record,
            now: try date(2026, 12, 28, 9),
            isReopened: true
        ) == .reopened)
    }

    @Test func aClosedOrExpiredChecklistNeverComesBackOnItsOwn() throws {
        let autoClosed = lifecycle(
            firstUse: try date(2026, 12, 20, 9),
            autoClosedAt: try date(2026, 12, 21, 9)
        )
        // Even with every record deleted afterwards, closure is monotonic.
        #expect(SetupChecklist.state(lifecycle: autoClosed, now: try date(2026, 12, 22, 9)) == .autoClosed)

        let expired = lifecycle(firstUse: try date(2026, 12, 20, 9), expiredAt: try date(2026, 12, 27, 0, 1))
        #expect(SetupChecklist.state(lifecycle: expired, now: try date(2026, 12, 28, 9)) == .expired)
    }

    @Test func anExistingInstallShowsNothing() throws {
        let record = lifecycle(
            firstUse: try date(2026, 12, 20, 9),
            disposition: .notEnrolled
        )
        #expect(SetupChecklist.state(lifecycle: record, now: try date(2026, 12, 21, 9)) == .notEnrolled)
        #expect(SetupChecklist.state(
            lifecycle: record,
            now: try date(2026, 12, 21, 9),
            isReopened: true
        ) == .notEnrolled)
    }

    // MARK: Ordering

    @Test func theNextIncompleteTaskFollowsTheContractOrder() throws {
        #expect(SetupChecklist.nextIncompleteTask(SetupChecklist.taskStates(inputs: SetupChecklistInputs()))
            == .addCommitments)

        let withCommitment = SetupChecklistInputs(
            commitments: [SetupChecklistCommitment(kind: .onceOff, dueDateISO: "2026-12-24")]
        )
        #expect(SetupChecklist.nextIncompleteTask(SetupChecklist.taskStates(inputs: withCommitment))
            == .dueMorningReminder)

        #expect(SetupChecklist.nextIncompleteTask(SetupChecklist.taskStates(inputs: completeInputs)) == nil)
    }
}
