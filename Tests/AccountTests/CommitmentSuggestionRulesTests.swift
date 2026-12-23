import Foundation
import Testing
@testable import Account

/// FIN-399 (issue #399): which commitment an imported movement might belong to. These tests hold the
/// answer-independent half: the rule itself, its reasons, its confidence words, ambiguity, silence,
/// and the movements it must not touch. The confirmation step and the bank adapters are not here.
struct CommitmentSuggestionRulesTests {

    // MARK: Fixtures

    private let rentID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private let electricityID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
    private let insuranceID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!

    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func movement(
        amount: String = "1500.00",
        currency: String = "ZAR",
        on day: String,
        description: String = "",
        linked: UUID? = nil
    ) throws -> SuggestableMovement {
        SuggestableMovement(
            id: UUID(),
            amountCanonical: amount,
            currencyCode: currency,
            date: try date(day),
            description: description,
            linkedCommitmentID: linked
        )
    }

    private func occurrence(
        _ commitmentID: UUID,
        _ name: String,
        amount: String = "1500.00",
        currency: String = "ZAR",
        on day: String
    ) throws -> SuggestableOccurrence {
        SuggestableOccurrence(
            commitmentID: commitmentID,
            commitmentName: name,
            occurrenceDate: try date(day),
            amountCanonical: amount,
            currencyCode: currency
        )
    }

    // MARK: One clear match

    @Test func anAmountOnTheDueDateAndANameIsLikely() throws {
        let movement = try movement(on: "2026-03-01", description: "RENT MARCH DEBIT")
        let rent = try occurrence(rentID, "Rent", on: "2026-03-01")

        let suggestions = CommitmentSuggestionRules.suggestions(for: movement, among: [rent])

        #expect(suggestions.count == 1)
        #expect(suggestions[0].occurrence.commitmentID == rentID)
        #expect(suggestions[0].confidence == .likely)
        #expect(suggestions[0].reasons.contains(.sameAmount))
        #expect(suggestions[0].reasons.contains(.nearDate(daysApart: 0)))
        #expect(suggestions[0].reasons.contains(.descriptionNamesCommitment))
    }

    @Test func anAmountAloneIsOnlyPossible() throws {
        let movement = try movement(on: "2026-03-20", description: "CARD PURCHASE")
        let rent = try occurrence(rentID, "Rent", on: "2026-03-01")

        let suggestions = CommitmentSuggestionRules.suggestions(for: movement, among: [rent])

        #expect(suggestions.count == 1)
        #expect(suggestions[0].confidence == .possible)
        #expect(suggestions[0].reasons == [.sameAmount])
    }

    @Test func aNearDateWithTheSameAmountIsLikely() throws {
        let movement = try movement(on: "2026-03-03", description: "DEBIT ORDER")
        let rent = try occurrence(rentID, "Rent", on: "2026-03-01")

        let suggestions = CommitmentSuggestionRules.suggestions(for: movement, among: [rent])

        #expect(suggestions.count == 1)
        #expect(suggestions[0].confidence == .likely)
        #expect(suggestions[0].reasons.contains(.nearDate(daysApart: 2)))
    }

    @Test func aDateOutsideTheWindowIsNotAReson() throws {
        let movement = try movement(on: "2026-03-20", description: "")
        let rent = try occurrence(rentID, "Rent", on: "2026-03-01")

        let suggestions = CommitmentSuggestionRules.suggestions(for: movement, among: [rent])

        #expect(suggestions[0].reasons == [.sameAmount])
        #expect(!suggestions[0].reasons.contains { if case .nearDate = $0 { return true } else { return false } })
    }

    @Test func aDifferentAmountIsNeverSuggested() throws {
        let movement = try movement(amount: "1499.99", on: "2026-03-01", description: "RENT")
        let rent = try occurrence(rentID, "Rent", amount: "1500.00", on: "2026-03-01")

        #expect(CommitmentSuggestionRules.suggestions(for: movement, among: [rent]).isEmpty)
    }

    @Test func aDifferentCurrencyIsNeverSuggested() throws {
        let movement = try movement(currency: "USD", on: "2026-03-01")
        let rent = try occurrence(rentID, "Rent", currency: "ZAR", on: "2026-03-01")

        #expect(CommitmentSuggestionRules.suggestions(for: movement, among: [rent]).isEmpty)
    }

    // MARK: Ambiguity and silence

    @Test func aMovementThatFitsTwoCommitmentsShowsBoth() throws {
        let movement = try movement(amount: "500.00", on: "2026-03-02", description: "DEBIT ORDER")
        let electricity = try occurrence(electricityID, "Electricity", amount: "500.00", on: "2026-03-01")
        let insurance = try occurrence(insuranceID, "Insurance", amount: "500.00", on: "2026-03-03")

        let suggestions = CommitmentSuggestionRules.suggestions(for: movement, among: [electricity, insurance])

        #expect(suggestions.count == 2)
        #expect(Set(suggestions.map(\.occurrence.commitmentID)) == [electricityID, insuranceID])
        // The closer one comes first.
        #expect(suggestions[0].occurrence.commitmentID == electricityID)
    }

    @Test func aMovementThatFitsNothingGetsNoSuggestions() throws {
        let movement = try movement(amount: "42.00", on: "2026-03-02")
        let rent = try occurrence(rentID, "Rent", amount: "1500.00", on: "2026-03-01")

        #expect(CommitmentSuggestionRules.suggestions(for: movement, among: [rent]).isEmpty)
    }

    @Test func aMovementWithNoCandidatesAtAllGetsNoSuggestions() throws {
        let movement = try movement(on: "2026-03-01")

        #expect(CommitmentSuggestionRules.suggestions(for: movement, among: []).isEmpty)
    }

    @Test func onlyAFewSuggestionsAreReturned() throws {
        let movement = try movement(amount: "100.00", on: "2026-03-01")
        let occurrences = try (1...5).map { index in
            try occurrence(UUID(), "Commitment \(index)", amount: "100.00", on: "2026-03-01")
        }

        let suggestions = CommitmentSuggestionRules.suggestions(for: movement, among: occurrences)

        #expect(suggestions.count == CommitmentSuggestionRules.maximumSuggestions)
    }

    // MARK: Movements and suggestions the rule must leave alone

    @Test func anAlreadyLinkedMovementIsNotSuggested() throws {
        let movement = try movement(on: "2026-03-01", description: "RENT", linked: rentID)
        let rent = try occurrence(rentID, "Rent", on: "2026-03-01")

        #expect(CommitmentSuggestionRules.suggestions(for: movement, among: [rent]).isEmpty)
    }

    @Test func anIgnoredSuggestionIsNotOfferedAgain() throws {
        let movement = try movement(amount: "500.00", on: "2026-03-02")
        let electricity = try occurrence(electricityID, "Electricity", amount: "500.00", on: "2026-03-01")
        let insurance = try occurrence(insuranceID, "Insurance", amount: "500.00", on: "2026-03-03")

        let suggestions = CommitmentSuggestionRules.suggestions(
            for: movement,
            among: [electricity, insurance],
            ignoring: [electricityID]
        )

        #expect(suggestions.map(\.occurrence.commitmentID) == [insuranceID])
    }

    @Test func aNameTooShortToBeDistinctiveIsNotMatched() throws {
        let movement = try movement(amount: "20.00", on: "2026-03-01", description: "TV LICENCE")
        let tv = try occurrence(UUID(), "TV", amount: "20.00", on: "2026-03-01")

        let suggestions = CommitmentSuggestionRules.suggestions(for: movement, among: [tv])

        #expect(suggestions[0].reasons == [.sameAmount, .nearDate(daysApart: 0)])
    }

    @Test func aNameMatchesThroughCaseAndPunctuation() throws {
        #expect(CommitmentSuggestionRules.namesCommitment("CHECKERS-67 PURCHASE", "Checkers 67"))
        #expect(CommitmentSuggestionRules.namesCommitment("debit order: rent", "Rent"))
        #expect(!CommitmentSuggestionRules.namesCommitment("unrelated text", "Rent"))
    }

    // MARK: The words on the row

    @Test func theReasonReadsAsASentenceFragmentNotAScore() throws {
        let movement = try movement(on: "2026-03-01", description: "RENT")
        let rent = try occurrence(rentID, "Rent", on: "2026-03-01")

        let suggestion = try #require(CommitmentSuggestionRules.suggestions(for: movement, among: [rent]).first)

        #expect(suggestion.reasonText == "the same amount, due that day, the description names it")
        #expect(!suggestion.reasonText.contains("%"))
        #expect(!suggestion.reasonText.lowercased().contains("score"))
    }
}
