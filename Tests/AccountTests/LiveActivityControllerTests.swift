import Foundation
import SwiftData
import Testing
@testable import Account

/// Policy tests for the Live Activity engine (BL-12): lifecycle, dismissal, preference and
/// completion rules, all through a fake driver so no ActivityKit is involved.
@MainActor
struct LiveActivityControllerTests {
    private let sessionA = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
    private let sessionB = UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!

    private let content = LiveActivityContent(
        periodLabel: "December account",
        status: .inProgress,
        answered: 3,
        total: 10
    )

    private final class FakeDriver: LiveActivityDriver {
        var isAvailable: Bool = true
        var activityIsVisible: Bool = true
    }

    private func makeDefaults() throws -> (UserDefaults, () -> Void) {
        let suite = "live-activity-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    // MARK: Preference

    @Test func preferenceDefaultsToOnAndPersists() throws {
        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        #expect(LiveActivityPreferences.isEnabled(in: defaults))
        LiveActivityPreferences.setEnabled(false, in: defaults)
        #expect(LiveActivityPreferences.isEnabled(in: defaults) == false)
        LiveActivityPreferences.setEnabled(true, in: defaults)
        #expect(LiveActivityPreferences.isEnabled(in: defaults))
    }


    // MARK: One source for the content

    /// An open amendment sits in a lineage that already has a completed snapshot. The activity must
    /// still say in progress: the user is answering it, and deriving the status from the presence of
    /// a completed snapshot pushed "Completed" to the Lock Screen while they were still working.
    @Test func anOpenAmendmentIsInProgressEvenWithACompletedSnapshotInTheLineage() throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        let context = container.mainContext

        let start = "2026-12-01"
        let end = "2026-12-31"
        let completed = CompletedAccountSnapshotRecord(
            periodStartDateISO: start,
            periodEndDateISO: end,
            versionNumber: 1,
            sourceWorkingAccountID: UUID()
        )
        context.insert(completed)
        let amendment = WorkingAccountRecord(
            periodStartDateISO: start,
            periodEndDateISO: end,
            versionNumber: 2,
            parentSnapshotID: completed.id
        )
        context.insert(amendment)
        context.insert(WorkingAccountEntryRecord(workingAccountID: amendment.id, commitmentID: UUID()))
        try context.save()

        let content = try #require(try MonthlyAccountStore.liveActivityContent(
            workingAccountID: amendment.id,
            in: context
        ))
        #expect(content.status == .inProgress)
        #expect(content.answered == 0)
        #expect(content.total == 1)
        // The same figures the Settings card shows, because both read the overview.
        let period = try #require(try? AccountingPeriod(
            startDate: try CivilDate(iso8601: start),
            endDate: try CivilDate(iso8601: end)
        ))
        let overview = try MonthlyAccountStore.overview(for: period, in: context)
        #expect(content.periodLabel == overview.label)
        #expect(content.answered == overview.answeredCount)
        #expect(content.total == overview.entryCount)
    }

    // MARK: Beginning a session

    @Test func sessionBeganStartsActivityWhenEnabledAndAvailable() {
        let driver = FakeDriver()
        var state = LiveActivityState()
        let command = LiveActivityController.sessionBegan(
            state: &state, sessionID: sessionA, content: content, enabled: true, driver: driver
        )
        #expect(command == .start(sessionID: sessionA, content: content))
        #expect(state.activeSessionID == sessionA)
    }

    @Test func sessionBeganDoesNothingWhenPreferenceOff() {
        let driver = FakeDriver()
        var state = LiveActivityState()
        let command = LiveActivityController.sessionBegan(
            state: &state, sessionID: sessionA, content: content, enabled: false, driver: driver
        )
        #expect(command == .nothing)
        #expect(state.activeSessionID == nil)
    }

    @Test func sessionBeganDoesNothingWhenPlatformUnavailable() {
        let driver = FakeDriver()
        driver.isAvailable = false
        var state = LiveActivityState()
        let command = LiveActivityController.sessionBegan(
            state: &state, sessionID: sessionA, content: content, enabled: true, driver: driver
        )
        #expect(command == .nothing)
    }

    @Test func reopeningTheActiveSessionRefreshesInsteadOfRestarting() {
        let driver = FakeDriver()
        var state = LiveActivityState()
        _ = LiveActivityController.sessionBegan(
            state: &state, sessionID: sessionA, content: content, enabled: true, driver: driver
        )
        let command = LiveActivityController.sessionBegan(
            state: &state, sessionID: sessionA, content: content, enabled: true, driver: driver
        )
        #expect(command == .update(content: content))
        #expect(state.activeSessionID == sessionA)
    }

    // MARK: Progress

    /// Five answered of five is finished work, whatever the account's own status says. The compact
    /// presentation keyed its glyph off the status, so a session with every entry answered still
    /// drew an empty circle beside "5/5".
    @Test func everyEntryAnsweredCountsAsCompleteWhateverTheStatus() {
        let full = AccountActivityAttributes.ContentState(
            periodLabel: "December account",
            statusRawValue: LiveActivityContent.LiveActivityAccountStatus.inProgress.rawValue,
            answered: 5,
            total: 5
        )
        #expect(full.isComplete)
        let partial = AccountActivityAttributes.ContentState(
            periodLabel: "December account",
            statusRawValue: LiveActivityContent.LiveActivityAccountStatus.inProgress.rawValue,
            answered: 4,
            total: 5
        )
        #expect(partial.isComplete == false)
        let empty = AccountActivityAttributes.ContentState(
            periodLabel: "Monthly account",
            statusRawValue: LiveActivityContent.LiveActivityAccountStatus.inProgress.rawValue,
            answered: 0,
            total: 0
        )
        #expect(empty.isComplete == false)
    }

    // MARK: Progress updates

    @Test func progressOnlyUpdatesTheActiveSession() {
        let driver = FakeDriver()
        var state = LiveActivityState()
        _ = LiveActivityController.sessionBegan(
            state: &state, sessionID: sessionA, content: content, enabled: true, driver: driver
        )
        let more = LiveActivityContent(periodLabel: "December account", status: .inProgress, answered: 4, total: 10)
        #expect(LiveActivityController.progressChanged(state: &state, sessionID: sessionA, content: more) == .update(content: more))
        // A different session (or no active session) never updates.
        #expect(LiveActivityController.progressChanged(state: &state, sessionID: sessionB, content: more) == .nothing)
    }

    // MARK: Manual dismissal

    @Test func dismissalIsRespectedForTheRestOfTheSession() {
        let driver = FakeDriver()
        var state = LiveActivityState()
        _ = LiveActivityController.sessionBegan(
            state: &state, sessionID: sessionA, content: content, enabled: true, driver: driver
        )
        // The user dismisses the activity on the Lock Screen.
        driver.activityIsVisible = false
        #expect(LiveActivityController.reconcileVisibility(state: &state, sessionID: sessionA, driver: driver) == .nothing)
        #expect(state.dismissedSessionIDs == [sessionA])
        // Data changes, reopenings and a repeated begin do not recreate it (Decision 68).
        #expect(LiveActivityController.progressChanged(state: &state, sessionID: sessionA, content: content) == .nothing)
        #expect(LiveActivityController.sessionBegan(state: &state, sessionID: sessionA, content: content, enabled: true, driver: driver) == .nothing)
    }

    @Test func dismissalOfOneSessionDoesNotAffectAnother() {
        let driver = FakeDriver()
        var state = LiveActivityState(dismissedSessionIDs: [sessionA])
        let command = LiveActivityController.sessionBegan(
            state: &state, sessionID: sessionB, content: content, enabled: true, driver: driver
        )
        #expect(command == .start(sessionID: sessionB, content: content))
    }

    // MARK: Preference changes

    @Test func disablingEndsTheActivityImmediately() {
        let driver = FakeDriver()
        var state = LiveActivityState(activeSessionID: sessionA)
        let command = LiveActivityController.preferenceChanged(
            state: &state, enabled: false, sessionID: sessionA, content: content, driver: driver
        )
        #expect(command == .endNow)
        #expect(state.activeSessionID == nil)
        #expect(state.dismissedSessionIDs.isEmpty, "Switching off is not a Lock Screen dismissal")
    }

    @Test func reEnablingDuringTheSessionRestartsTheActivity() {
        let driver = FakeDriver()
        var state = LiveActivityState(dismissedSessionIDs: [sessionA])
        let command = LiveActivityController.preferenceChanged(
            state: &state, enabled: true, sessionID: sessionA, content: content, driver: driver
        )
        // Decision 95: re-enabling clears the dismissal and starts the session's one activity.
        #expect(command == .start(sessionID: sessionA, content: content))
        #expect(state.dismissedSessionIDs.isEmpty)
        #expect(state.activeSessionID == sessionA)
    }

    @Test func reEnablingAfterCompletionDoesNotRestart() {
        let driver = FakeDriver()
        var state = LiveActivityState(completedSessionIDs: [sessionA])
        let command = LiveActivityController.preferenceChanged(
            state: &state, enabled: true, sessionID: sessionA, content: content, driver: driver
        )
        #expect(command == .nothing)
    }

    // MARK: Completion

    @Test func completionEndsAfterTheFifteenMinuteWindow() {
        let driver = FakeDriver()
        var state = LiveActivityState(activeSessionID: sessionA)
        let final = LiveActivityContent(periodLabel: "December account", status: .completed, answered: 10, total: 10)
        let command = LiveActivityController.sessionCompleted(state: &state, sessionID: sessionA, content: final)
        #expect(command == .endAfterDelay(content: final, minutes: 15))
        #expect(state.activeSessionID == nil)
        #expect(state.completedSessionIDs == [sessionA])
    }

    @Test func completionWithoutAnActiveActivityJustRecordsIt() {
        var state = LiveActivityState()
        let command = LiveActivityController.sessionCompleted(state: &state, sessionID: sessionA, content: content)
        #expect(command == .nothing)
        #expect(state.completedSessionIDs == [sessionA])
    }

    @Test func aCompletedSessionNeverRestarts() {
        let driver = FakeDriver()
        var state = LiveActivityState(completedSessionIDs: [sessionA])
        #expect(LiveActivityController.sessionBegan(state: &state, sessionID: sessionA, content: content, enabled: true, driver: driver) == .nothing)
    }

    // MARK: State persistence

    @Test func stateRoundTripsThroughDefaults() throws {
        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        #expect(LiveActivityController.state(in: defaults) == LiveActivityState())
        let state = LiveActivityState(
            activeSessionID: sessionA,
            dismissedSessionIDs: [sessionB],
            completedSessionIDs: [sessionA]
        )
        LiveActivityController.saveState(state, in: defaults)
        #expect(LiveActivityController.state(in: defaults) == state)
    }

    @Test func corruptStateFallsBackToEmpty() throws {
        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        defaults.set(Data("junk".utf8), forKey: LiveActivityController.stateKey)
        #expect(LiveActivityController.state(in: defaults) == LiveActivityState())
    }
}
