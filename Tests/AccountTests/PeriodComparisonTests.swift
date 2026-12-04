import Foundation
import Testing
@testable import Account

struct PeriodComparisonTests {
    private let rent = UUID()
    private let school = UUID()
    private let water = UUID()
    private let category = UUID()

    private func entry(_ id: UUID, _ name: String, _ answer: AccountAnswer) -> TrendEntry {
        TrendEntry(
            commitmentID: id,
            commitmentName: name,
            categoryID: category,
            categoryLabel: "Household",
            answer: answer
        )
    }

    private func period(_ start: String, _ entries: [TrendEntry]) -> TrendPeriod {
        TrendPeriod(periodStartDateISO: start, periodEndDateISO: start, versionNumber: 1, entries: entries)
    }

    private func january() -> TrendPeriod {
        period("2027-01-01", [
            entry(rent, "Rent", .kept),
            entry(school, "School fees", .notKept),
            entry(water, "Water", .kept)
        ])
    }

    private func february() -> TrendPeriod {
        period("2027-02-01", [
            entry(rent, "Rent", .kept),
            entry(school, "School fees", .partlyKept)
        ])
    }

    @Test func sameAndChangedAnswersAreTold() {
        let result = PeriodComparisonEngine.compare(january(), february())
        let byID = Dictionary(uniqueKeysWithValues: result.commitments.map { ($0.commitmentID, $0.change) })
        #expect(byID[rent] == .same(.kept))
        #expect(byID[school] == .changed(from: .notKept, to: .partlyKept))
    }

    @Test func aCommitmentOnlyInTheEarlierPeriodIsReported() {
        let result = PeriodComparisonEngine.compare(january(), february())
        let byID = Dictionary(uniqueKeysWithValues: result.commitments.map { ($0.commitmentID, $0.change) })
        #expect(byID[water] == .onlyInEarlier(.kept))
    }

    @Test func aCommitmentOnlyInTheLaterPeriodIsReported() {
        let result = PeriodComparisonEngine.compare(february(), january())
        let byID = Dictionary(uniqueKeysWithValues: result.commitments.map { ($0.commitmentID, $0.change) })
        // Passed in the other order, January is still the earlier period.
        #expect(byID[water] == .onlyInEarlier(.kept))
        let added = period("2027-03-01", [entry(water, "Water", .notKept)])
        let again = PeriodComparisonEngine.compare(february(), added)
        let againByID = Dictionary(uniqueKeysWithValues: again.commitments.map { ($0.commitmentID, $0.change) })
        #expect(againByID[water] == .onlyInLater(.notKept))
    }

    @Test func argumentOrderDoesNotChangeTheResult() {
        #expect(
            PeriodComparisonEngine.compare(january(), february())
                == PeriodComparisonEngine.compare(february(), january())
        )
    }

    @Test func theEarlierPeriodIsTheOneThatStartsFirst() {
        let result = PeriodComparisonEngine.compare(february(), january())
        #expect(result.earlierStartDateISO == "2027-01-01")
        #expect(result.laterStartDateISO == "2027-02-01")
    }

    @Test func countsOfEachPeriodAreKept() {
        let result = PeriodComparisonEngine.compare(january(), february())
        #expect(result.earlierCounts == AnswerCounts(kept: 2, partlyKept: 0, notKept: 1))
        #expect(result.laterCounts == AnswerCounts(kept: 1, partlyKept: 1, notKept: 0))
    }

    @Test func summaryCountsMatchTheChanges() {
        let result = PeriodComparisonEngine.compare(january(), february())
        #expect(result.sameCount == 1)
        #expect(result.changedCount == 1)
        #expect(result.onlyInEarlierCount == 1)
        #expect(result.onlyInLaterCount == 0)
        #expect(result.commitments.count == 3)
    }

    @Test func commitmentsAreSortedByNameIgnoringCase() {
        let later = period("2027-02-01", [
            entry(UUID(), "zebra", .kept),
            entry(UUID(), "Apple", .kept),
            entry(UUID(), "mango", .kept)
        ])
        let result = PeriodComparisonEngine.compare(period("2027-01-01", []), later)
        #expect(result.commitments.map(\.commitmentName) == ["Apple", "mango", "zebra"])
    }

    @Test func aRenamedCommitmentUsesTheLaterName() {
        let earlier = period("2027-01-01", [entry(rent, "Rent", .kept)])
        let later = period("2027-02-01", [entry(rent, "Rent and levies", .kept)])
        let result = PeriodComparisonEngine.compare(earlier, later)
        #expect(result.commitments.map(\.commitmentName) == ["Rent and levies"])
    }

    @Test func twoEmptyPeriodsCompareToNothing() {
        let result = PeriodComparisonEngine.compare(period("2027-01-01", []), period("2027-02-01", []))
        #expect(result.commitments.isEmpty)
        #expect(result.earlierCounts.total == 0)
        #expect(result.laterCounts.total == 0)
    }
}
