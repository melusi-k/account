import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-12 (issue #87): a category's rollover rule survives a backup.
///
/// The rule decides every later period boundary. A backup that kept the budgets and dropped the
/// rules would restore into a store where every category quietly fell back to reset, and the user
/// would find out when a balance they expected to carry did not. These tests drive export, replace
/// and merge, and the checks that keep a file with an unknown or doubled rule from being applied.
@MainActor
struct RolloverRuleArchiveTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container.mainContext
    }

    private func makeDefaults() throws -> (UserDefaults, () -> Void) {
        let suite = "fin12-rules-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    @Test func aRuleSurvivesAnArchiveRoundTrip() throws {
        let source = try makeContext()
        let target = try makeContext()
        let (sourceDefaults, cleanSource) = try makeDefaults()
        defer { cleanSource() }
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        let carrying = UUID()
        let resetting = UUID()
        source.insert(RolloverRuleRecord(categoryID: carrying, rule: .carry, updatedAt: t0))
        source.insert(RolloverRuleRecord(categoryID: resetting, rule: .reset, updatedAt: t0))
        try source.save()

        let payload = try ArchiveExporter.export(from: source, defaults: sourceDefaults, appVersion: "test", now: t0)
        #expect(payload.rolloverRules?.count == 2, "the archive carries every rule")
        #expect(payload.counts.rolloverRules == 2)

        _ = try ArchiveImporter.replace(payload, into: target, defaults: targetDefaults)

        let restored = try target.fetch(FetchDescriptor<RolloverRuleRecord>())
        #expect(restored.count == 2)
        #expect(restored.first { $0.categoryID == carrying }?.rule == .carry)
        #expect(restored.first { $0.categoryID == resetting }?.rule == .reset)
        #expect(restored.first { $0.categoryID == carrying }?.updatedAt == t0)
    }

    @Test func aRestoreRemovesARuleTheArchiveDoesNotHold() throws {
        let source = try makeContext()
        let target = try makeContext()
        let (sourceDefaults, cleanSource) = try makeDefaults()
        defer { cleanSource() }
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        let kept = UUID()
        source.insert(RolloverRuleRecord(categoryID: kept, rule: .carry, updatedAt: t0))
        try source.save()
        target.insert(RolloverRuleRecord(categoryID: UUID(), rule: .carry))
        try target.save()

        let payload = try ArchiveExporter.export(from: source, defaults: sourceDefaults, appVersion: "test", now: t0)
        _ = try ArchiveImporter.replace(payload, into: target, defaults: targetDefaults)

        let restored = try target.fetch(FetchDescriptor<RolloverRuleRecord>())
        #expect(restored.map(\.categoryID) == [kept], "a replace leaves exactly the archive's rules")
    }

    @Test func anOlderArchiveWithNoRulesLeavesTheStoresRulesAlone() throws {
        let source = try makeContext()
        let target = try makeContext()
        let (sourceDefaults, cleanSource) = try makeDefaults()
        defer { cleanSource() }
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        let local = UUID()
        target.insert(RolloverRuleRecord(categoryID: local, rule: .carry))
        try target.save()

        var payload = try ArchiveExporter.export(from: source, defaults: sourceDefaults, appVersion: "test", now: t0)
        payload.rolloverRules = nil
        _ = try ArchiveImporter.replace(payload, into: target, defaults: targetDefaults)

        let rules = try target.fetch(FetchDescriptor<RolloverRuleRecord>())
        #expect(rules.count == 1)
        #expect(rules.first?.categoryID == local)
        #expect(rules.first?.rule == .carry, "a file that says nothing about rules does not reset them")
    }

    @Test func mergingTheSameFileTwiceKeepsOneRulePerCategory() throws {
        let source = try makeContext()
        let target = try makeContext()
        let (sourceDefaults, cleanSource) = try makeDefaults()
        defer { cleanSource() }
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        let category = UUID()
        source.insert(RolloverRuleRecord(categoryID: category, rule: .carry, updatedAt: t0))
        try source.save()

        let payload = try ArchiveExporter.export(from: source, defaults: sourceDefaults, appVersion: "test", now: t0)
        _ = try ArchiveImporter.merge(payload, into: target, defaults: targetDefaults)
        _ = try ArchiveImporter.merge(payload, into: target, defaults: targetDefaults)

        let rules = try target.fetch(FetchDescriptor<RolloverRuleRecord>())
        #expect(rules.count == 1)
        #expect(rules.first?.categoryID == category)
        #expect(rules.first?.rule == .carry)
    }

    @Test func aFileWithAnUnknownRuleIsRefusedNotReadAsReset() throws {
        let source = try makeContext()
        let (sourceDefaults, cleanSource) = try makeDefaults()
        defer { cleanSource() }

        source.insert(RolloverRuleRecord(categoryID: UUID(), rule: .carry))
        try source.save()

        var payload = try ArchiveExporter.export(from: source, defaults: sourceDefaults, appVersion: "test", now: t0)
        var rules = try #require(payload.rolloverRules)
        rules[0].ruleRawValue = "someFutureRule"
        payload.rolloverRules = rules

        #expect(!ArchiveCodec.validate(payload).isEmpty)
    }

    @Test func aFileWithTwoRulesForOneCategoryIsRefused() throws {
        let source = try makeContext()
        let (sourceDefaults, cleanSource) = try makeDefaults()
        defer { cleanSource() }

        source.insert(RolloverRuleRecord(categoryID: UUID(), rule: .carry))
        try source.save()

        var payload = try ArchiveExporter.export(from: source, defaults: sourceDefaults, appVersion: "test", now: t0)
        var rules = try #require(payload.rolloverRules)
        var second = rules[0]
        second.id = UUID()
        rules.append(second)
        payload.rolloverRules = rules

        #expect(!ArchiveCodec.validate(payload).isEmpty)
    }

    @Test func aConflictingRuleIsLabelledWithTheCategorysName() throws {
        let source = try makeContext()
        let target = try makeContext()
        let (sourceDefaults, cleanSource) = try makeDefaults()
        defer { cleanSource() }

        let category = FinancialCategoryRecord(name: "Groceries", kindRawValue: FinancialCategoryKind.expense.rawValue, sortOrder: 1)
        source.insert(category)
        source.insert(RolloverRuleRecord(categoryID: category.id, rule: .carry, updatedAt: t0))
        try source.save()
        // The same category on this device, with the opposite choice.
        target.insert(FinancialCategoryRecord(
            id: category.id, name: "Groceries", kindRawValue: FinancialCategoryKind.expense.rawValue, sortOrder: 1
        ))
        target.insert(RolloverRuleRecord(categoryID: category.id, rule: .reset, updatedAt: t0))
        try target.save()

        let payload = try ArchiveExporter.export(from: source, defaults: sourceDefaults, appVersion: "test", now: t0)
        let summary = try ArchiveImporter.previewMerge(payload, into: target)

        let conflict = try #require(summary.conflicts.first { $0.kind == .rolloverRule })
        #expect(conflict.label == "Groceries", "a person choosing sees the category, not its identifier")
    }
}
