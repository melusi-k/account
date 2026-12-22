import Foundation
import SwiftData
import Testing
@testable import Account

/// #262: the rules, candidates and suggestions the later stages learn from and review, and the
/// invariants that make them readable back.
@MainActor
struct CategoryIntelligenceRecordTests {
    private let categoryID = UUID()

    @Test func aUserWideRuleCarriesNoAccount() throws {
        let rule = try CategoryRuleRecord(
            scope: .user,
            transactionKindRawValue: TransactionKind.expense.rawValue,
            matchPattern: "checkers",
            targetCategoryID: categoryID,
            provenance: .userDefined
        )
        #expect(rule.accountID == nil)
        #expect(rule.isEnabled)
        #expect(!rule.isSuppressed)
    }

    @Test func anAccountScopedRuleWithoutAnAccountIsRefused() {
        #expect(throws: CategoryIntelligenceError.accountRequiredForAccountScope) {
            _ = try CategoryRuleRecord(
                scope: .account,
                accountID: nil,
                transactionKindRawValue: TransactionKind.expense.rawValue,
                matchPattern: "checkers",
                targetCategoryID: categoryID,
                provenance: .userDefined
            )
        }
    }

    @Test func aUserWideRuleWithAnAccountIsRefused() {
        #expect(throws: CategoryIntelligenceError.accountNotAllowedForUserScope) {
            _ = try CategoryRuleRecord(
                scope: .user,
                accountID: UUID(),
                transactionKindRawValue: TransactionKind.expense.rawValue,
                matchPattern: "checkers",
                targetCategoryID: categoryID,
                provenance: .userDefined
            )
        }
    }

    @Test func aRuleNeedsAPattern() {
        #expect(throws: CategoryIntelligenceError.patternRequired) {
            _ = try CategoryRuleRecord(
                scope: .user,
                transactionKindRawValue: TransactionKind.expense.rawValue,
                matchPattern: "   ",
                targetCategoryID: categoryID,
                provenance: .userDefined
            )
        }
    }

    @Test func aCandidateIsNotATransactionUntilItIsCommitted() {
        let candidate = CategoryCandidateRecord(
            transactionKindRawValue: TransactionKind.expense.rawValue,
            amountCanonical: "285.50",
            currencyCode: "ZAR",
            dateISO: "2026-12-19",
            descriptionText: "CHECKERS"
        )
        #expect(candidate.committedTransactionID == nil, "a review artifact is not a committed movement")
    }

    @Test func aSuggestionKeepsTheIdentityARetryIsMatchedOn() {
        let candidate = CategoryCandidateRecord(
            transactionKindRawValue: TransactionKind.expense.rawValue,
            amountCanonical: "285.50",
            currencyCode: "ZAR",
            dateISO: "2026-12-19",
            descriptionText: "CHECKERS"
        )
        let suggestion = CategorySuggestionRecord(
            candidateID: candidate.id,
            proposedCategoryID: categoryID,
            confidenceBandRawValue: "high"
        )
        #expect(suggestion.statusRawValue == CategorySuggestionStatus.pending.rawValue)
        #expect(suggestion.committedTransactionID == nil)
        // The operation identity is set once and does not change, which is what makes a retry the
        // same operation rather than a second one.
        let identity = suggestion.operationID
        #expect(suggestion.operationID == identity)
    }
}
