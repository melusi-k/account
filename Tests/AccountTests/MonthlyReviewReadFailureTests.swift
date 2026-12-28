import Foundation
import SwiftData
import Testing
@testable import Account

/// #393: the monthly review must not turn a failed read into a figure.
///
/// The review used to write `(try? read) ?? []` at each of its reads. A failed read then arrived as
/// "no goals are configured", "no rows this period", "no contributions", and the section printed the
/// resulting zeroes as figures. These tests drive each read's failure in turn and require the review
/// to refuse rather than answer, and they check the other half too: with nothing armed, the same
/// review still computes.
@MainActor
struct MonthlyReviewReadFailureTests {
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

    /// A store with one goal, so the savings section reaches the period read and the contributions
    /// read rather than returning early at the empty-goals guard.
    private func seededContainer() throws -> ModelContainer {
        let container = try makeContainer()
        try SavingsGoalManagement.createGoal(SavingsGoalDraft(name: "Rainy day"), in: container.mainContext)
        return container
    }

    @Test("A failed read makes the review refuse rather than report zeroes")
    func everyArmedReadMakesTheReviewRefuse() throws {
        let container = try seededContainer()
        let context = container.mainContext
        let january = try AccountingCalendarEngine.period(containing: try date("2026-01-15"), accountingDay: 1)

        for read in MonthlyReviewReadFault.Read.all {
            MonthlyReviewReadFault.failingRead = read
            defer { MonthlyReviewReadFault.clear() }

            #expect(throws: MonthlyReviewReadError.self) {
                _ = try MonthlyReviewEngine.review(period: january, today: try date("2026-01-20"), in: context)
            }
            MonthlyReviewReadFault.clear()
        }
    }

    @Test("With nothing armed the same review still computes")
    func theSameReviewStillComputesWhenNothingFails() throws {
        let container = try seededContainer()
        let context = container.mainContext
        let january = try AccountingCalendarEngine.period(containing: try date("2026-01-15"), accountingDay: 1)

        MonthlyReviewReadFault.clear()
        let review = try MonthlyReviewEngine.review(period: january, today: try date("2026-01-20"), in: context)

        // The goal exists, so the savings section has a line: a review that refused here would be the
        // other fault, a screen that cannot show a period it can read.
        let savings = try #require(review.sections.first { $0.kind == .savings })
        #expect(!savings.lines.isEmpty)
    }

    @Test("An armed read that the review never reaches does not make it refuse")
    func anArmedReadOutsideThePathChangesNothing() throws {
        // An empty store returns at the savings section's empty-goals guard, so the period and
        // contribution reads are never made. Arming one of them must not turn a review that can be
        // computed into a refusal.
        let container = try makeContainer()
        let context = container.mainContext
        let january = try AccountingCalendarEngine.period(containing: try date("2026-01-15"), accountingDay: 1)

        MonthlyReviewReadFault.failingRead = MonthlyReviewReadFault.Read.periodTransactions
        defer { MonthlyReviewReadFault.clear() }

        let review = try MonthlyReviewEngine.review(period: january, today: try date("2026-01-20"), in: context)
        let savings = try #require(review.sections.first { $0.kind == .savings })
        #expect(savings.lines.isEmpty)
    }
}
