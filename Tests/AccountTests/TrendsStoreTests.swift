import Foundation
import SwiftData
import Testing
@testable import Account

@MainActor
struct TrendsStoreTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container.mainContext
    }

    private func addSnapshot(
        in context: ModelContext,
        start: String,
        end: String,
        version: Int,
        answers: [(name: String, answer: String)]
    ) throws {
        let snapshot = CompletedAccountSnapshotRecord(
            periodStartDateISO: start,
            periodEndDateISO: end,
            versionNumber: version,
            sourceWorkingAccountID: UUID()
        )
        context.insert(snapshot)
        let categoryID = UUID()
        for item in answers {
            context.insert(CompletedAccountEntrySnapshotRecord(
                snapshotID: snapshot.id,
                originalCommitmentID: UUID(),
                commitmentName: item.name,
                commitmentKindRawValue: CommitmentKind.recurring.rawValue,
                categoryID: categoryID,
                categoryLabel: "Household",
                answerRawValue: item.answer
            ))
        }
        try context.save()
    }

    @Test func noSnapshotsGivesNoPeriods() throws {
        let context = try makeContext()
        #expect(try TrendsStore.completedPeriods(in: context).isEmpty)
    }

    @Test func eachLineageUsesItsLatestCompletedVersion() throws {
        let context = try makeContext()
        try addSnapshot(in: context, start: "2027-01-01", end: "2027-01-31", version: 1, answers: [
            (name: "Rent", answer: AccountAnswer.notKept.rawValue)
        ])
        try addSnapshot(in: context, start: "2027-01-01", end: "2027-01-31", version: 2, answers: [
            (name: "Rent", answer: AccountAnswer.kept.rawValue),
            (name: "Water", answer: AccountAnswer.kept.rawValue)
        ])
        try addSnapshot(in: context, start: "2027-02-01", end: "2027-02-28", version: 1, answers: [
            (name: "Rent", answer: AccountAnswer.partlyKept.rawValue)
        ])
        let periods = try TrendsStore.completedPeriods(in: context)
        #expect(periods.count == 2)
        let january = periods.first { $0.periodStartDateISO == "2027-01-01" }
        #expect(january?.versionNumber == 2)
        #expect(january?.entries.count == 2)
        let february = periods.first { $0.periodStartDateISO == "2027-02-01" }
        #expect(february?.entries.first?.answer == .partlyKept)
    }

    @Test func anUnknownStoredAnswerIsSkippedNotGuessed() throws {
        let context = try makeContext()
        try addSnapshot(in: context, start: "2027-01-01", end: "2027-01-31", version: 1, answers: [
            (name: "Rent", answer: AccountAnswer.kept.rawValue),
            (name: "Mystery", answer: "somethingElse")
        ])
        let periods = try TrendsStore.completedPeriods(in: context)
        #expect(periods.first?.entries.map(\.commitmentName) == ["Rent"])
    }

    @Test func loadingNeverChangesStoredRecords() throws {
        let context = try makeContext()
        try addSnapshot(in: context, start: "2027-01-01", end: "2027-01-31", version: 1, answers: [
            (name: "Rent", answer: AccountAnswer.kept.rawValue)
        ])
        _ = try TrendsStore.completedPeriods(in: context)
        #expect(context.hasChanges == false)
        #expect(try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<CompletedAccountEntrySnapshotRecord>()).count == 1)
    }
}

