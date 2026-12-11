import Foundation
import SwiftData
import Testing
@testable import Account

/// The publisher is what makes the widget show anything: it reads the current period from the store
/// and writes the snapshot the extensions read. It had no test, and the widget on the owner's phone
/// showed its "open account" placeholder with rows in the store, so these tests pin the three states
/// the widget can be in and prove the snapshot comes from the store rather than from nothing.
@MainActor
struct SharedSnapshotPublisherTests {
    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func makeDirectory(_ label: String) throws -> (URL, () -> Void) {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "snapshot-publisher-\(label)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return (url, { try? FileManager.default.removeItem(at: url) })
    }

    private func makeContainer(storeURL: URL? = nil) throws -> ModelContainer {
        let configuration = storeURL.map { ModelConfiguration(url: $0) }
            ?? ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: configuration
        )
        TestContainerKeeper.hold(container)
        return container
    }

    @discardableResult
    private func onceOff(
        _ context: ModelContext,
        name: String,
        due: String,
        amount: String = "100"
    ) throws -> CommitmentRecord {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let category = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date(due)
        draft.amountText = amount
        draft.currencyCode = "ZAR"
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        return try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
    }

    /// The store the published v0.2.594 build wrote, copied out of the repository so a run never
    /// modifies the committed fixture.
    private func copyOfShippedStore() throws -> URL {
        let source = URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "Fixtures/v3-store/default.store")
        guard FileManager.default.fileExists(atPath: source.path()) else {
            throw SharedSnapshotPublisherTestError.missingFixture(source.path())
        }
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "snapshot-publisher-fixture-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in ["default.store", "default.store-wal", "default.store-shm"] {
            let from = source.deletingLastPathComponent().appending(path: name)
            guard FileManager.default.fileExists(atPath: from.path()) else { continue }
            try FileManager.default.copyItem(at: from, to: directory.appending(path: name))
        }
        return directory.appending(path: "default.store")
    }

    @Test func publishingFromAStoreTheShippedBuildWroteWritesThatPeriod() throws {
        let storeURL = try copyOfShippedStore()
        let container = try makeContainer(storeURL: storeURL)
        let (directory, cleanup) = try makeDirectory("shipped")
        defer { cleanup() }
        let snapshotStore = SharedSnapshotStore(directory: directory)

        // The fixture's own rows are three expenses dated 10, 12 and 20 January 2026, with a period
        // of 2026-01-01 to 2026-01-31. The date published for must fall inside that period; a date in
        // another year reads a period holding none of those rows and passes whatever the publisher
        // does with them.
        let january = Date(timeIntervalSince1970: 1_768_478_400) // 15 January 2026, 12:00 UTC
        SharedSnapshotPublisher.publish(
            in: container.mainContext,
            accountingDay: 1,
            store: snapshotStore,
            now: january
        )

        let written = try #require(snapshotStore.read(), "the publisher wrote no snapshot from the shipped store")
        #expect(written.periodLabel == "1 Jan – 31 Jan", "the label is the period the store's rows fall in")
        #expect(written.generatedAt == january, "the snapshot is written for the date it was published for")
        #expect(written.isInProgress == false)
        #expect(written.isCompleted == false)
        #expect(written.entries.isEmpty, "the fixture carries transactions and no commitments")
        #expect(written.progressText == "0 of 0")

        // The same store published for a date in the next period names that period, so the label
        // comes from the date the app publishes for and not from a constant.
        let (februaryDirectory, februaryCleanup) = try makeDirectory("shipped-february")
        defer { februaryCleanup() }
        let februaryStore = SharedSnapshotStore(directory: februaryDirectory)
        SharedSnapshotPublisher.publish(
            in: container.mainContext,
            accountingDay: 1,
            store: februaryStore,
            now: Date(timeIntervalSince1970: 1_770_724_800) // 10 February 2026, 12:00 UTC
        )

        let february = try #require(februaryStore.read())
        #expect(february.periodLabel == "1 Feb – 28 Feb", "the period follows the date published for")
        #expect(february.entries.isEmpty, "the fixture has no commitment to show in either period")
    }

    // MARK: The wiring that publishes on launch and on returning to the foreground

    /// The fault the owner hit was the wiring: the publisher worked and nothing called it. These two
    /// tests fail if either trigger stops publishing.
    @Test func appearingPublishesTheSnapshot() {
        var publishes = 0
        let refresher = SharedSnapshotRefresher { publishes += 1 }

        refresher.onAppear()

        #expect(publishes == 1, "launching the app publishes the snapshot once")
    }

    @Test func becomingActivePublishesTheSnapshot() {
        var publishes = 0
        let refresher = SharedSnapshotRefresher { publishes += 1 }

        refresher.onActive()

        #expect(publishes == 1, "coming back to the foreground publishes the snapshot")
    }

    @Test func publishingAnInProgressPeriodCarriesNamesAndAnswers() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try onceOff(context, name: "Aardvark", due: "2027-01-10")
        _ = try onceOff(context, name: "Zebra", due: "2027-01-20")
        let period = try AccountingCalendarEngine.period(containing: date("2027-01-15"), accountingDay: 1)
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        try MonthlyAccountStore.recordAnswer(entryID: entries[0].id, answer: .kept, note: nil, in: context)

        let (directory, cleanup) = try makeDirectory("in-progress")
        defer { cleanup() }
        let snapshotStore = SharedSnapshotStore(directory: directory)
        SharedSnapshotPublisher.publish(
            in: context,
            accountingDay: 1,
            store: snapshotStore,
            now: Date(timeIntervalSince1970: 1_800_000_000)
        )

        let written = try #require(snapshotStore.read())
        #expect(written.isInProgress)
        #expect(written.isCompleted == false)
        #expect(written.periodLabel == "1 Jan – 31 Jan")
        #expect(written.progressText == "1 of 2", "one of the two entries is answered")
        #expect(written.entries.map(\.name) == ["Aardvark", "Zebra"], "the widget shows names, never amounts")
        #expect(written.entries.map(\.isAnswered) == [true, false])
        #expect(written.entries.allSatisfy { $0.commitmentID != nil }, "an open entry can carry its quick action")
    }

    @Test func publishingACompletedPeriodCarriesItsFrozenRowsAndSaysCompleted() throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try onceOff(context, name: "Aardvark", due: "2027-01-10")
        _ = try onceOff(context, name: "Zebra", due: "2027-01-20")
        let period = try AccountingCalendarEngine.period(containing: date("2027-01-15"), accountingDay: 1)
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        for entry in try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context) {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        _ = try AccountHistoryStore.complete(
            accountID: account.id,
            in: context,
            now: Date(timeIntervalSince1970: 1_800_000_000)
        )

        let (directory, cleanup) = try makeDirectory("completed")
        defer { cleanup() }
        let snapshotStore = SharedSnapshotStore(directory: directory)
        SharedSnapshotPublisher.publish(
            in: context,
            accountingDay: 1,
            store: snapshotStore,
            now: Date(timeIntervalSince1970: 1_800_000_000)
        )

        let written = try #require(snapshotStore.read())
        #expect(written.isCompleted, "a completed period is not a period that was never started")
        #expect(written.isInProgress == false)
        #expect(written.progressText == "2 of 2", "the frozen rows are the completed account's own")
        #expect(written.entries.map(\.name) == ["Aardvark", "Zebra"])
        #expect(
            written.entries.allSatisfy { $0.commitmentID == nil && $0.quickAction == nil },
            "history is read-only, so a completed row offers no quick action"
        )
    }

    @Test func publishingIsSilentWhenTheContainerIsUnavailable() throws {
        let container = try makeContainer()
        let store = SharedSnapshotStore(groupIdentifier: "group.invalid.\(UUID().uuidString)")
        #expect(store.isAvailable == false)
        // No throw and no file: the app must never fail because a widget cannot be told anything.
        SharedSnapshotPublisher.publish(in: container.mainContext, accountingDay: 1, store: store)
    }
}

enum SharedSnapshotPublisherTestError: Error, CustomStringConvertible {
    case missingFixture(String)

    var description: String {
        switch self {
        case .missingFixture(let path):
            return "The published-build store fixture is missing at \(path)."
        }
    }
}
