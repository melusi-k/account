import Foundation
import Testing
@testable import Account

struct TrendsEngineTests {
    private let rent = UUID()
    private let school = UUID()
    private let household = UUID()
    private let family = UUID()

    private func entry(
        _ commitmentID: UUID,
        _ name: String,
        _ categoryID: UUID,
        _ category: String,
        _ answer: AccountAnswer
    ) -> TrendEntry {
        TrendEntry(
            commitmentID: commitmentID,
            commitmentName: name,
            categoryID: categoryID,
            categoryLabel: category,
            answer: answer
        )
    }

    private func period(_ start: String, _ end: String, version: Int = 1, _ entries: [TrendEntry]) -> TrendPeriod {
        TrendPeriod(periodStartDateISO: start, periodEndDateISO: end, versionNumber: version, entries: entries)
    }

    private func threeMonths() -> [TrendPeriod] {
        [
            period("2027-01-01", "2027-01-31", [
                entry(rent, "Rent", household, "Household", .kept),
                entry(school, "School fees", family, "Family", .notKept)
            ]),
            period("2027-02-01", "2027-02-28", [
                entry(rent, "Rent", household, "Household", .kept),
                entry(school, "School fees", family, "Family", .partlyKept)
            ]),
            period("2027-03-01", "2027-03-31", [
                entry(rent, "Rent", household, "Household", .partlyKept),
                entry(school, "School fees", family, "Family", .kept)
            ])
        ]
    }

    @Test func emptyInputGivesEmptySummary() {
        let summary = TrendsEngine.summary(of: [], limit: 6)
        #expect(summary.isEmpty)
        #expect(summary.commitments.isEmpty)
        #expect(summary.totals == AnswerCounts())
    }

    @Test func limitBelowOneGivesEmptySummary() {
        #expect(TrendsEngine.summary(of: threeMonths(), limit: 0).isEmpty)
        #expect(TrendsEngine.summary(of: threeMonths(), limit: -3).isEmpty)
    }

    @Test func periodsAreNewestFirstAndCountsAddUp() {
        let summary = TrendsEngine.summary(of: threeMonths(), limit: 12)
        #expect(summary.periods.map(\.periodStartDateISO) == ["2027-03-01", "2027-02-01", "2027-01-01"])
        #expect(summary.periods[0].counts == AnswerCounts(kept: 1, partlyKept: 1, notKept: 0))
        #expect(summary.periods[2].counts == AnswerCounts(kept: 1, partlyKept: 0, notKept: 1))
        #expect(summary.totals == AnswerCounts(kept: 3, partlyKept: 2, notKept: 1))
        #expect(summary.totals.total == 6)
    }

    @Test func limitKeepsTheMostRecentPeriodsOnly() {
        let summary = TrendsEngine.summary(of: threeMonths(), limit: 2)
        #expect(summary.periods.map(\.periodStartDateISO) == ["2027-03-01", "2027-02-01"])
        #expect(summary.totals == AnswerCounts(kept: 2, partlyKept: 2, notKept: 0))
    }

    @Test func inputOrderDoesNotMatter() {
        let forward = TrendsEngine.summary(of: threeMonths(), limit: 12)
        let reversed = TrendsEngine.summary(of: Array(threeMonths().reversed()), limit: 12)
        #expect(forward == reversed)
    }

    @Test func anAmendedPeriodCountsOnceAsItsHighestVersion() {
        var periods = threeMonths()
        periods.append(period("2027-01-01", "2027-01-31", version: 2, [
            entry(rent, "Rent", household, "Household", .kept),
            entry(school, "School fees", family, "Family", .kept)
        ]))
        let summary = TrendsEngine.summary(of: periods, limit: 12)
        #expect(summary.periods.count == 3)
        let january = summary.periods.first { $0.periodStartDateISO == "2027-01-01" }
        #expect(january?.versionNumber == 2)
        #expect(january?.counts == AnswerCounts(kept: 2, partlyKept: 0, notKept: 0))
        #expect(summary.totals.total == 6)
    }

    @Test func categoriesAreCountedPerPeriodAndSortedByLabel() {
        let summary = TrendsEngine.summary(of: threeMonths(), limit: 1)
        let categories = summary.periods[0].categories
        #expect(categories.map(\.categoryLabel) == ["Family", "Household"])
        #expect(categories[0].counts == AnswerCounts(kept: 1, partlyKept: 0, notKept: 0))
        #expect(categories[1].counts == AnswerCounts(kept: 0, partlyKept: 1, notKept: 0))
    }

    @Test func commitmentAnswersReadOldestFirstWithCounts() {
        let summary = TrendsEngine.summary(of: threeMonths(), limit: 12)
        let schoolTrend = summary.commitments.first { $0.commitmentID == school }
        #expect(schoolTrend?.answers.map(\.answer) == [.notKept, .partlyKept, .kept])
        #expect(schoolTrend?.answers.map(\.periodStartDateISO) == ["2027-01-01", "2027-02-01", "2027-03-01"])
        #expect(schoolTrend?.counts == AnswerCounts(kept: 1, partlyKept: 1, notKept: 1))
    }

    @Test func commitmentsAreSortedByNameIgnoringCase() {
        let apple = UUID()
        var periods = threeMonths()
        periods.append(period("2027-04-01", "2027-04-30", [
            entry(apple, "apples", household, "Household", .kept)
        ]))
        let names = TrendsEngine.summary(of: periods, limit: 12).commitments.map(\.commitmentName)
        #expect(names == ["apples", "Rent", "School fees"])
    }

    @Test func aCommitmentMissingFromAPeriodHasNoAnswerThere() {
        let periods = [
            period("2027-01-01", "2027-01-31", [entry(rent, "Rent", household, "Household", .kept)]),
            period("2027-02-01", "2027-02-28", [
                entry(rent, "Rent", household, "Household", .kept),
                entry(school, "School fees", family, "Family", .kept)
            ])
        ]
        let summary = TrendsEngine.summary(of: periods, limit: 12)
        let schoolTrend = summary.commitments.first { $0.commitmentID == school }
        #expect(schoolTrend?.answers.count == 1)
        #expect(schoolTrend?.answers.first?.periodStartDateISO == "2027-02-01")
    }

    @Test func aRenamedCommitmentShowsItsMostRecentName() {
        let periods = [
            period("2027-01-01", "2027-01-31", [entry(rent, "Rent", household, "Household", .kept)]),
            period("2027-02-01", "2027-02-28", [entry(rent, "Rent and levies", household, "Household", .kept)])
        ]
        let summary = TrendsEngine.summary(of: periods, limit: 12)
        #expect(summary.commitments.map(\.commitmentName) == ["Rent and levies"])
    }

    @Test func aPeriodWithNoEntriesStillAppearsWithZeroCounts() {
        let periods = [period("2027-01-01", "2027-01-31", [])]
        let summary = TrendsEngine.summary(of: periods, limit: 12)
        #expect(summary.periods.count == 1)
        #expect(summary.periods[0].counts.total == 0)
        #expect(summary.commitments.isEmpty)
    }
}
