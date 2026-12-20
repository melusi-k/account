import Foundation
import Testing
@testable import Account

/// #287 — the answered comparison's rules, without a store or a screen.
///
/// The line is only honest if an answer is only ever an explicit saved answer, and if both periods
/// state their own denominator. These tests hold that line.
struct MonthlyAnswerComparisonTests {
    @Test func onlyAnExplicitAnswerCounts() throws {
        let counts = MonthlyAnswerComparisonReader.counts(answers: [
            AccountAnswer.kept.rawValue,
            nil,
            AccountAnswer.notKept.rawValue,
            AccountAnswer.partlyKept.rawValue,
            nil
        ])

        #expect(counts.answered == 3)
        #expect(counts.eligible == 5)
        #expect(counts.unanswered == 2)
    }

    @Test func anUnreadableAnswerIsNotAnAnswer() throws {
        // A stored value that no longer maps to an answer is not evidence the person answered.
        let counts = MonthlyAnswerComparisonReader.counts(answers: ["kept", "somethingElse", nil])

        #expect(counts.answered == 1)
        #expect(counts.eligible == 3)
    }

    @Test func aPaymentIsNotAnAnswer() throws {
        // There is no payment input here at all: the only thing that can count is a saved answer.
        let counts = MonthlyAnswerComparisonReader.counts(answers: [nil, nil, nil])
        #expect(counts.answered == 0)
        #expect(counts.unanswered == 3)
    }

    @Test func theLineStatesThisPeriodsOwnCounts() throws {
        let comparison = MonthlyAnswerComparison(
            current: MonthlyAnswerCounts(answered: 3, eligible: 7),
            previous: nil,
            isFrozen: false
        )

        #expect(comparison.line == "Answered 3 of 7")
    }

    @Test func theLineStatesBothDenominatorsWhenThereIsAPreviousPeriod() throws {
        let comparison = MonthlyAnswerComparison(
            current: MonthlyAnswerCounts(answered: 3, eligible: 7),
            previous: MonthlyAnswerCounts(answered: 5, eligible: 9),
            isFrozen: false
        )

        // Differing denominators are visible, so the two counts cannot be read as a like-for-like
        // percentage.
        #expect(comparison.line == "Answered 3 of 7 · last period 5 of 9")
    }

    @Test func aPreviousPeriodWithNothingEligibleIsNotCompared() throws {
        let comparison = MonthlyAnswerComparison(
            current: MonthlyAnswerCounts(answered: 2, eligible: 4),
            previous: MonthlyAnswerCounts(answered: 0, eligible: 0),
            isFrozen: false
        )

        #expect(comparison.line == "Answered 2 of 4")
    }

    @Test func aFrozenPeriodKeepsItsOwnCounts() throws {
        let comparison = MonthlyAnswerComparison(
            current: MonthlyAnswerCounts(answered: 4, eligible: 4),
            previous: MonthlyAnswerCounts(answered: 2, eligible: 6),
            isFrozen: true
        )

        #expect(comparison.isFrozen)
        #expect(comparison.line == "Answered 4 of 4 · last period 2 of 6")
        #expect(comparison.current.unanswered == 0)
    }

    @Test func theLineCarriesNoPercentageOrVerdict() throws {
        let comparison = MonthlyAnswerComparison(
            current: MonthlyAnswerCounts(answered: 3, eligible: 7),
            previous: MonthlyAnswerCounts(answered: 5, eligible: 9),
            isFrozen: false
        )

        #expect(comparison.line.contains("%") == false)
        #expect(comparison.line.lowercased().contains("score") == false)
        #expect(comparison.line.lowercased().contains("streak") == false)
    }
}
