import Darwin
import Foundation
import SwiftData
import Testing
@testable import Account

/// #197: what an answer costs the main thread. The walkthrough drops characters typed while the app
/// is busy, and the answer path is the work that runs around it.
///
/// Each step the answer path takes is measured on its own, as its own test, so a slow step is named
/// by the suite's failure rather than hidden inside one combined number: the write, the full re-read
/// of the entries, the pending-changes read and the snapshot publish. The ceilings are deliberately
/// generous — this guards against a step going from milliseconds to seconds, it is not a benchmark —
/// and every measured value is printed to the log as well.
@MainActor
struct WalkthroughAnswerCostTests {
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

    private func milliseconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1_000_000_000_000_000
    }

    /// Whether a wall-clock ceiling means anything in this run.
    ///
    /// Under the thread sanitizer it does not: instrumentation multiplies the cost of every memory
    /// access, so the number measures the sanitizer rather than the app. That was not a theory; the
    /// snapshot publish measured 6962ms against a 500ms ceiling in a sanitizer run whose pull request
    /// changed one Markdown file. The ceiling stays at full strength in the normal build-and-test run,
    /// where it can fail honestly, and the sanitizer run asserts the work still completes and prints
    /// the number without failing on it. The workflow sets the variable; nothing else does, so a local
    /// run keeps the ceiling.
    private static var timingCeilingsApply: Bool {
        if ProcessInfo.processInfo.environment["ACCOUNT_TIMING_ASSERTIONS"] == "off" { return false }
        return !isRunningUnderThreadSanitizer
    }

    /// Whether this process was built with the thread sanitizer.
    ///
    /// The workflow sets `ACCOUNT_TIMING_ASSERTIONS=off` for the sanitizer job, and that is not
    /// enough on its own: the value does not reach the hosted test process, so the ceiling was
    /// still asserted there. The run on 21 December proved it — the publish measured 550ms against
    /// the 500ms ceiling under the sanitizer, with no "ceiling not asserted" line, and failed a head
    /// that changed one UI test file. Asking the process what it has loaded cannot be lost in
    /// transit the way a runner's variable can: the sanitizer runtime sits inside the process it
    /// instruments, so the process itself can say whether it is there.
    private static var isRunningUnderThreadSanitizer: Bool {
        if ProcessInfo.processInfo.environment["TSAN_OPTIONS"] != nil { return true }
        // The sanitizer runtime is linked into the process it instruments and exports this symbol,
        // so asking the process what it can resolve needs nothing to be forwarded from the runner.
        return dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") != nil
    }

    /// Asserts the ceiling where it means something, and states the number where it does not.
    private func expectUnderCeiling(_ value: Double, _ what: String) {
        if Self.timingCeilingsApply {
            #expect(value < 500, "\(what) took \(value)ms")
        } else {
            print("MEASURE #197 ceiling not asserted under the sanitizer: \(what) took \(value)ms")
        }
    }

    /// The store's own tests begin an account from a single once-off commitment due inside the
    /// period, so this fixture does the same. A larger synthetic store was tried and abandoned:
    /// `begin` returns nil unless the period's eligible set is non-empty, and the synthetic
    /// commitments did not satisfy eligibility, so there was no account to measure at all. A bigger
    /// store has to come from a path that actually produces one, not from a fixture that looks big.
    @discardableResult
    private func seed(_ context: ModelContext) throws -> CommitmentRecord {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let category = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var draft = CommitmentDraft()
        draft.name = "Rent"
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2027-01-10")
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let record = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
        try context.save()
        return record
    }

    /// A started account with every entry unanswered, ready for one answer to be measured.
    private func startedAccount() throws -> (ModelContext, UUID) {
        let container = try makeContainer()
        let context = container.mainContext
        try seed(context)
        let period = try AccountingCalendarEngine.period(containing: date("2027-01-15"), accountingDay: 1)
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        return (context, account.id)
    }

    /// The measurement only means anything on a store that has entries, so this says so on its own:
    /// if the setup stops producing a realistic account, this test names itself in the failure list
    /// rather than letting four timing tests fail for a reason that has nothing to do with time.
    @Test func theAccountHasEntriesToMeasure() throws {
        let (context, accountID) = try startedAccount()
        let entries = try MonthlyAccountStore.walkthroughEntries(for: accountID, sort: .alphabetical, in: context)
        print("MEASURE #197 entries \(entries.count)")
        #expect(!entries.isEmpty, "the seeded account has no entries")
    }

    @Test func theAnswerWriteIsCheap() throws {
        let (context, accountID) = try startedAccount()
        let entries = try MonthlyAccountStore.walkthroughEntries(for: accountID, sort: .alphabetical, in: context)
        let first = try #require(entries.first)
        let clock = ContinuousClock()
        let started = clock.now
        try MonthlyAccountStore.recordAnswer(entryID: first.id, answer: .kept, note: nil, in: context)
        let write = milliseconds(clock.now - started)
        print("MEASURE #197 write \(write)ms")
        expectUnderCeiling(write, "the answer write")
    }

    @Test func theEntriesRereadIsCheap() throws {
        let (context, accountID) = try startedAccount()
        let clock = ContinuousClock()
        let started = clock.now
        let entries = try MonthlyAccountStore.walkthroughEntries(for: accountID, sort: .alphabetical, in: context)
        let reread = milliseconds(clock.now - started)
        print("MEASURE #197 reread \(reread)ms for \(entries.count) entries")
        expectUnderCeiling(reread, "the entries re-read")
    }

    @Test func thePendingChangesReadIsCheap() throws {
        let (context, accountID) = try startedAccount()
        let clock = ContinuousClock()
        let started = clock.now
        _ = try? AccountHistoryStore.pendingChanges(workingAccountID: accountID, in: context)
        let pending = milliseconds(clock.now - started)
        print("MEASURE #197 pending \(pending)ms")
        expectUnderCeiling(pending, "the pending-changes read")
    }

    @Test func theSnapshotPublishIsCheap() throws {
        let (context, _) = try startedAccount()
        let clock = ContinuousClock()

        // The first publish in a fresh process pays for the store's first read and the shared
        // container's first write. On the merged head 2674da2 that first publish measured 1342ms,
        // while the same publish measured 1.07ms in a run whose store was already warm: the ceiling
        // fired on a first-touch cost, not on the operation it exists to protect, and it failed that
        // head's release. So the first publish warms the path and its number is printed, and the
        // ceiling applies to the publish a person actually repeats. A real regression is in both
        // numbers, so nothing is hidden by this; the budget itself is unchanged at 500ms.
        let firstStarted = clock.now
        SharedSnapshotPublisher.publish(in: context, accountingDay: 1)
        let first = milliseconds(clock.now - firstStarted)
        print("MEASURE #197 publish (first, not asserted) \(first)ms")

        let started = clock.now
        SharedSnapshotPublisher.publish(in: context, accountingDay: 1)
        let publish = milliseconds(clock.now - started)
        print("MEASURE #197 publish \(publish)ms")
        expectUnderCeiling(publish, "the snapshot publish")
    }
}
