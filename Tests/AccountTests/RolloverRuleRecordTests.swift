import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-12 (issue #87): the rollover rule record, and the promise that adding it does not cost a store
/// written by a build that carried version 9.
///
/// A version 9 store, with a savings goal and a carried balance in it, opens through the current plan
/// with both still readable. A rule is stored and read back, one per category, and a stored value this
/// build does not know is reported as unknown rather than read as the default reset.
@MainActor
struct RolloverRuleRecordTests {
    private func temporaryStoreURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "rollover-rule-store-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: "default.store")
    }

    @Test func aVersionNineStoreOpensAtTheCurrentVersionWithItsRecordsIntact() throws {
        let storeURL = try temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent()) }
        let categoryID = UUID()

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountSchemaV9.self),
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = ModelContext(container)
            context.insert(AccountSchemaV8.SavingsGoalRecord(
                name: "Holiday fund",
                targetAmountCanonical: "5000",
                currencyCode: "ZAR"
            ))
            context.insert(AccountSchemaV9.RolloverEventRecord(
                categoryID: categoryID,
                fromPeriodStartISO: "2026-01-01",
                toPeriodStartISO: "2026-02-01",
                amountCanonical: "-620.5",
                currencyCode: "ZAR"
            ))
            try context.save()
        }

        let before = try #require(StoreDiagnostics.recordedMetadata(at: storeURL))
        let beforeHashes = try #require(before["NSStoreModelVersionHashes"] as? [String: Data])
        #expect(beforeHashes["RolloverEventRecord"] != nil, "the fixture is a version 9 store")
        #expect(beforeHashes["RolloverRuleRecord"] == nil, "a version 9 store knows no rule record")

        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(url: storeURL)
        )
        let context = container.mainContext

        let goals = try context.fetch(FetchDescriptor<SavingsGoalRecord>())
        #expect(goals.count == 1)
        #expect(goals.first?.name == "Holiday fund")

        let events = try context.fetch(FetchDescriptor<RolloverEventRecord>())
        #expect(events.count == 1)
        #expect(events.first?.categoryID == categoryID)
        #expect(events.first?.amountCanonical == "-620.5")
        #expect(events.first?.fromPeriodStartISO == "2026-01-01")

        let rules = try context.fetch(FetchDescriptor<RolloverRuleRecord>())
        #expect(rules.isEmpty, "no rule exists until the user sets one, so every category stays on reset")
    }

    @Test func aRuleIsStoredAndReadBackPerCategory() throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        let context = container.mainContext
        let carrying = UUID()
        let resetting = UUID()

        context.insert(RolloverRuleRecord(categoryID: carrying, rule: .carry))
        context.insert(RolloverRuleRecord(categoryID: resetting, rule: .reset))
        try context.save()

        let stored = try context.fetch(FetchDescriptor<RolloverRuleRecord>())
        #expect(stored.count == 2)
        #expect(stored.first { $0.categoryID == carrying }?.rule == .carry)
        #expect(stored.first { $0.categoryID == resetting }?.rule == .reset)
    }

    @Test func aStoredValueThisBuildDoesNotKnowIsNotReadAsReset() {
        let record = RolloverRuleRecord(categoryID: UUID(), rule: .carry)
        record.ruleRawValue = "someFutureRule"

        #expect(record.rule == nil)
    }
}
