import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-11's archive side, and FIN-10's: a backup has to carry the goals a contribution points at and
/// the review a completed period froze. A file that keeps the links and drops what they point at is
/// silent data loss in the one file whose whole job is to be restorable.
@MainActor
struct SavingsGoalArchiveTests {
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
        let suite = "fin11-archive-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func amount(_ value: String, _ currencyCode: String = "ZAR") throws -> DecimalAmount {
        try DecimalAmount(value: value, currencyCode: currencyCode)
    }

    @Test func aGoalAContributionAndACompletedReviewSurviveARestore() throws {
        let source = try makeContext()
        let (sourceDefaults, cleanSource) = try makeDefaults()
        defer { cleanSource() }
        let target = try makeContext()
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: source)
        let savingsCategory = try #require(
            try FinancialCategoryManagement.category(matchingImportedLabel: "Emergency fund", in: source)
        )
        let goal = try SavingsGoalManagement.createGoal(
            SavingsGoalDraft(name: "Emergency fund", targetAmountText: "20000", currencyCode: "ZAR"),
            in: source
        )
        let draft = SavingsGoalManagement.contributionDraft(
            goalID: goal.id,
            amount: try amount("5000"),
            date: try date("2026-01-10"),
            categoryID: savingsCategory.id
        )
        let contribution = try TransactionManagement.create(draft, accountingDay: 1, in: source)

        // A completed period carries a frozen review and the explanation the user wrote on a line.
        let january = try AccountingCalendarEngine.period(containing: date("2026-01-15"), accountingDay: 1)
        source.insert(CompletedAccountSnapshotRecord(
            periodStartDateISO: january.startDate.iso8601,
            periodEndDateISO: january.endDate.iso8601,
            versionNumber: 1,
            sourceWorkingAccountID: UUID()
        ))
        let explanation = ReviewExplanationRecord(
            periodLineageKey: "\(january.startDate.iso8601)|\(january.endDate.iso8601)",
            periodStartISO: january.startDate.iso8601,
            periodEndISO: january.endDate.iso8601,
            lineKey: "savings|\(goal.id.uuidString)|ZAR",
            explanationText: "Moved the bonus across."
        )
        source.insert(explanation)
        let completedReview = CompletedReviewRecord(
            snapshotID: UUID(),
            periodLineageKey: explanation.periodLineageKey,
            periodStartISO: explanation.periodStartISO,
            periodEndISO: explanation.periodEndISO,
            completedAt: t0,
            payloadJSON: "{}"
        )
        source.insert(completedReview)
        try source.save()

        let payload = try ArchiveExporter.export(from: source, defaults: sourceDefaults, appVersion: "test", now: t0)
        #expect(payload.savingsGoals?.count == 1)
        #expect(payload.reviewExplanations?.count == 1)
        #expect(payload.completedReviews?.count == 1)

        _ = try ArchiveImporter.replace(payload, into: target, defaults: targetDefaults)

        let restoredGoal = try #require(try SavingsGoalManagement.goal(id: goal.id, in: target))
        #expect(restoredGoal.name == "Emergency fund")
        #expect(restoredGoal.targetAmount?.canonicalValue == "20000")
        #expect(restoredGoal.currencyCode == "ZAR")

        let restoredContribution = try #require(try TransactionManagement.transaction(id: contribution.id, in: target))
        #expect(restoredContribution.linkedSavingsGoalID == goal.id)
        #expect(try SavingsGoalManagement.progress(forGoalID: goal.id, in: target)["ZAR"] == 5000)

        let restoredExplanations = try target.fetch(FetchDescriptor<ReviewExplanationRecord>())
        #expect(restoredExplanations.map(\.explanationText) == ["Moved the bonus across."])

        let restoredReviews = try target.fetch(FetchDescriptor<CompletedReviewRecord>())
        #expect(restoredReviews.count == 1)
        #expect(restoredReviews.first?.snapshotID == completedReview.snapshotID)
    }
}
