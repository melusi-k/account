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

    /// A store with the number of commitments a real month can carry: forty recurring commitments
    /// due on the first and forty once-off commitments spread across the month.
    @discardableResult
    private func seed(_ context: ModelContext, recurring: Int = 40, onceOff: Int = 40) throws -> Int {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let category = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        for index in 0..<recurring {
            var draft = CommitmentDraft()
            draft.name = "Recurring \(index)"
            draft.categoryID = category.id
            draft.kind = .recurring
            draft.recurringFirstDueDate = try date("2027-01-01")
            draft.recurringActivationDate = try date("2027-01-01")
            draft.recurringFrequency = .monthly
            draft.amountText = "1000.00"
            draft.currencyCode = "ZAR"
            let validated = try #require(CommitmentDraftValidation.validated(draft))
            _ = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
        }
        for index in 0..<onceOff {
            var draft = CommitmentDraft()
            draft.name = "Once off \(index)"
            draft.categoryID = category.id
            draft.kind = .onceOff
            draft.onceOffDueDate = try date("2027-01-\(String(format: "%02d", (index % 27) + 1))")
            let validated = try #require(CommitmentDraftValidation.validated(draft))
            _ = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
        }
        try context.save()
        return recurring + onceOff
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
        #expect(entries.count >= 40, "the seeded account has only \(entries.count) entries")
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
        #expect(write < 500, "the answer write took \(write)ms")
    }

    @Test func theEntriesRereadIsCheap() throws {
        let (context, accountID) = try startedAccount()
        let clock = ContinuousClock()
        let started = clock.now
        let entries = try MonthlyAccountStore.walkthroughEntries(for: accountID, sort: .alphabetical, in: context)
        let reread = milliseconds(clock.now - started)
        print("MEASURE #197 reread \(reread)ms for \(entries.count) entries")
        #expect(reread < 500, "the entries re-read took \(reread)ms")
    }

    @Test func thePendingChangesReadIsCheap() throws {
        let (context, accountID) = try startedAccount()
        let clock = ContinuousClock()
        let started = clock.now
        _ = try? AccountHistoryStore.pendingChanges(workingAccountID: accountID, in: context)
        let pending = milliseconds(clock.now - started)
        print("MEASURE #197 pending \(pending)ms")
        #expect(pending < 500, "the pending-changes read took \(pending)ms")
    }

    @Test func theSnapshotPublishIsCheap() throws {
        let (context, _) = try startedAccount()
        let clock = ContinuousClock()
        let started = clock.now
        SharedSnapshotPublisher.publish(in: context, accountingDay: 1)
        let publish = milliseconds(clock.now - started)
        print("MEASURE #197 publish \(publish)ms")
        #expect(publish < 500, "the snapshot publish took \(publish)ms")
    }
}
