import Foundation
import SwiftData
import Testing
@testable import Account

/// Issue #197: the numbers behind the fifteen seconds.
///
/// The answer path runs the store work below on the main thread, in the same turn as the tap. This
/// times each of those paths on a store the size of the one the UI suite builds, so one run says how
/// much of the block is store work and how much is left for the widget and Live Activity requests,
/// which no test can time from here.
///
/// Printed, not asserted: this measures a simulator, and a threshold here would gate a pull request
/// on a machine nobody is watching. The UI test's own report is what proves the fix.
struct AnswerPathCostTests {
    @MainActor
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    @MainActor
    private func seed(_ container: ModelContainer, commitments count: Int) throws {
        let context = container.mainContext
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let category = try #require(try context.fetch(FetchDescriptor<CategoryRecord>()).first)
        for index in 0..<count {
            var draft = CommitmentDraft()
            draft.name = "Cost \(index)"
            draft.categoryID = category.id
            draft.kind = .onceOff
            // A due date inside January 2027, so every commitment is eligible in the period timed.
            draft.onceOffDueDate = try CivilDate(iso8601: "2027-01-\(String(format: "%02d", index % 20 + 1))")
            let validated = try #require(CommitmentDraftValidation.validated(draft))
            // allowDuplicate: the names differ by one digit, and the duplicate check is an edit
            // distance of one or two edits, so every consecutive "Cost N" would collide with the
            // one before it. This seed is a store of a given size, not a test of that check.
            _ = try CommitmentManagement.createCommitment(validated, allowDuplicate: true, accountingDay: 1, in: context)
        }
    }

    @MainActor
    @Test("Cost of each path an answer runs on the main thread")
    func answerPathCost() throws {
        let container = try makeContainer()
        let context = container.mainContext
        // Twenty-four commitments: the UI suite's store reaches the low twenties by the time the
        // walkthrough journey runs, and the per-commitment reads in this path scale with it.
        try seed(container, commitments: 24)
        let period = try AccountingCalendarEngine.period(
            containing: try CivilDate(iso8601: "2027-01-15"),
            accountingDay: 1
        )
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(
            for: account.id,
            sort: .alphabetical,
            in: context
        )
        let entry = try #require(entries.first)
        try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)

        func time(_ label: String, _ work: () throws -> Void) rethrows {
            let start = ProcessInfo.processInfo.systemUptime
            try work()
            let seconds = ProcessInfo.processInfo.systemUptime - start
            print(String(format: "ANSWER-PATH COST %@ %.3fs", label, seconds))
        }

        try time("walkthroughEntries") {
            _ = try MonthlyAccountStore.walkthroughEntries(
                for: account.id,
                sort: .alphabetical,
                in: context
            )
        }
        try time("schedulesByCommitment") {
            _ = try MonthlyAccountStore.schedulesByCommitment(in: context)
        }
        try time("currentPeriodOverview") {
            _ = try MonthlyAccountStore.currentPeriodOverview(accountingDay: 1, in: context)
        }
        try time("liveActivityContent") {
            _ = try MonthlyAccountStore.liveActivityContent(workingAccountID: account.id, in: context)
        }

        // The publish writes a real file rather than skipping the write, so the file work is in the
        // number instead of being the one part that quietly did nothing.
        let directory = URL.temporaryDirectory.appending(path: "answer-path-cost-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        time("sharedSnapshotPublish") {
            SharedSnapshotPublisher.publish(
                in: context,
                accountingDay: 1,
                store: SharedSnapshotStore(directory: directory)
            )
        }
    }
}
