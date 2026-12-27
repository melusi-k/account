import Foundation
import SwiftData
import Testing
@testable import Account

/// #197: reading the walkthrough used to cost one pause fetch per commitment in the store.
///
/// `schedulesByCommitment` fetched every commitment and then fetched that commitment's pause
/// intervals inside the loop, so the walkthrough's read was linear in the number of fetches rather
/// than linear in the number of entries. Answering one entry reads the walkthrough more than once,
/// on the main thread, in the same turn as the tap — the turn a person is typing the note into —
/// and on a store with a few hundred commitments that turn was long enough to lose characters.
///
/// This measures the marginal cost of one more commitment and compares it with the cost of one
/// fetch on the same store, so it does not depend on how fast the machine is and does not care what
/// the fixed cost of a read is. One more commitment may cost a little; it may not cost a fetch.
///
/// It measures the store read and nothing else. The snapshot publish is not in it: its file write is
/// the contract the widget and the Watch rely on, and its timeline reload is off the main thread
/// after this change, which no unit test here can observe.
@MainActor
struct WalkthroughReadCostTests {
    /// Each fixture is its own store on disk, so the two sizes cannot see each other's commitments.
    private struct Fixture {
        let directory: URL
        let container: ModelContainer
        let context: ModelContext
        let accountID: UUID
    }

    private func makeFixture(commitments count: Int, tag: String) throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("walkthrough-read-cost-\(tag)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let schema = Schema(versionedSchema: AccountCurrentSchema.self)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: AccountMigrationPlan.self,
            configurations: [ModelConfiguration(url: directory.appendingPathComponent("store.store"))]
        )
        let context = ModelContext(container)
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let category = try #require(try context.fetch(FetchDescriptor<CategoryRecord>()).first)
        for index in 0..<count {
            var draft = CommitmentDraft()
            draft.name = "\(tag) commitment \(index)"
            draft.categoryID = category.id
            draft.kind = .onceOff
            draft.onceOffDueDate = try CivilDate(iso8601: "2027-01-10")
            let validated = try #require(CommitmentDraftValidation.validated(draft))
            // The app refuses a name that is within two edits of an existing one, which is the right
            // rule for a person and the wrong one for a fixture: "large commitment 1" is one edit from
            // "large commitment 2". Seeding is not what this test is about, so it seeds past the check.
            _ = try CommitmentManagement.createCommitment(
                validated,
                allowDuplicate: true,
                accountingDay: 1,
                in: context
            )
        }
        try context.save()
        let period = try AccountingCalendarEngine.period(
            containing: CivilDate(iso8601: "2027-01-15"),
            accountingDay: 1
        )
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        try context.save()
        return Fixture(directory: directory, container: container, context: context, accountID: account.id)
    }

    private func measure(_ body: () throws -> Void) rethrows -> TimeInterval {
        let start = ContinuousClock.now
        try body()
        let parts = (ContinuousClock.now - start).components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1_000_000_000_000_000_000
    }

    private func median(_ samples: [TimeInterval]) -> TimeInterval {
        let sorted = samples.sorted()
        return sorted[sorted.count / 2]
    }

    @Test("#197: one more commitment in the store does not cost another fetch to read the walkthrough")
    func readingTheWalkthroughDoesNotFetchPerCommitment() throws {
        let small = try makeFixture(commitments: 6, tag: "small")
        let large = try makeFixture(commitments: 60, tag: "large")
        defer {
            try? FileManager.default.removeItem(at: small.directory)
            try? FileManager.default.removeItem(at: large.directory)
        }

        // The unit is one fetch of the commitment table on the same store, measured the same way as
        // everything else here. A read that costs a handful of fetches is fine; a read that costs one
        // fetch per commitment is the fault.
        var fetchSamples: [TimeInterval] = []
        var smallSamples: [TimeInterval] = []
        var largeSamples: [TimeInterval] = []
        for _ in 0..<5 {
            fetchSamples.append(try measure {
                _ = try large.context.fetch(FetchDescriptor<CommitmentRecord>())
            })
            smallSamples.append(try measure {
                _ = try MonthlyAccountStore.walkthroughEntries(
                    for: small.accountID,
                    sort: .alphabetical,
                    in: small.context
                )
            })
            largeSamples.append(try measure {
                _ = try MonthlyAccountStore.walkthroughEntries(
                    for: large.accountID,
                    sort: .alphabetical,
                    in: large.context
                )
            })
        }

        let fetch = median(fetchSamples)
        let smallRead = median(smallSamples)
        let largeRead = median(largeSamples)
        // 54 is the difference between the two fixture sizes: what one more commitment costs.
        let perCommitment = max(0, largeRead - smallRead) / 54

        #expect(fetch > 0)
        // 0.4 of a fetch is the line: a little per-commitment work is expected, because each entry is
        // mapped and its occurrences worked out, and that work is not what this is about.
        #expect(
            perCommitment < fetch * 0.4,
            """
            Each extra commitment added \(perCommitment)s to reading the walkthrough, and one fetch on \
            the same store costs \(fetch)s. Reading 6 commitments took \(smallRead)s and reading 60 took \
            \(largeRead)s, so the read is fetching per commitment rather than once.
            """
        )
    }
}
