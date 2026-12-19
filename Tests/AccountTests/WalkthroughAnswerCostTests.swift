import Foundation
import SwiftData
import Testing
@testable import Account

/// #197: what an answer costs the main thread. The walkthrough drops characters typed while the app
/// is busy, and the answer path is the work that runs around it. This measures the three steps that
/// path takes, on a store with a realistic number of commitments, so the fix is aimed at the step
/// that actually costs the time rather than at a guess.
///
/// The ceilings are deliberately generous: this is a guard against a step going from milliseconds to
/// seconds, not a benchmark. The measured numbers are printed so a CI log carries the evidence.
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

    /// Milliseconds in a measured duration, for the printed evidence.
    private func milliseconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1_000_000_000_000_000
    }

    /// A store with the number of commitments a real month can carry: forty recurring commitments
    /// due on the first and forty once-off commitments spread across the month.
    @discardableResult
    private func seed(_ context: ModelContext, recurring: Int = 40, onceOff: Int = 40) throws -> [CommitmentRecord] {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let category = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var created: [CommitmentRecord] = []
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
            created.append(try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context))
        }
        for index in 0..<onceOff {
            var draft = CommitmentDraft()
            draft.name = "Once off \(index)"
            draft.categoryID = category.id
            draft.kind = .onceOff
            draft.onceOffDueDate = try date("2027-01-\(String(format: "%02d", (index % 27) + 1))")
            let validated = try #require(CommitmentDraftValidation.validated(draft))
            created.append(try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context))
        }
        try context.save()
        return created
    }

    /// The cost of answering one entry, split into the three steps the answer path takes: the write,
    /// the full re-read of the entries, and the snapshot publish that follows both.
    @Test func anAnswerIsCheapEnoughNotToBlockTyping() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seed(context)
        let period = try AccountingCalendarEngine.period(containing: date("2027-01-15"), accountingDay: 1)
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(entries.count == 80)
        let first = try #require(entries.first)

        let clock = ContinuousClock()

        var started = clock.now
        try MonthlyAccountStore.recordAnswer(entryID: first.id, answer: .kept, note: nil, in: context)
        let write = milliseconds(clock.now - started)

        started = clock.now
        _ = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        let reread = milliseconds(clock.now - started)

        started = clock.now
        SharedSnapshotPublisher.publish(in: context, accountingDay: 1)
        let publish = milliseconds(clock.now - started)

        started = clock.now
        _ = try? AccountHistoryStore.pendingChanges(workingAccountID: account.id, in: context)
        let pending = milliseconds(clock.now - started)

        print("MEASURE #197 answer: write \(write)ms, entries re-read \(reread)ms, snapshot publish \(publish)ms, pending changes \(pending)ms, total \(write + reread + publish + pending)ms")

        // Generous ceilings: each step should be milliseconds, and none of them may become a stall.
        #expect(write < 500, "the answer write took \(write)ms")
        #expect(reread < 500, "the entries re-read took \(reread)ms")
        #expect(publish < 500, "the snapshot publish took \(publish)ms")
    }
}
