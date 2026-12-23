import Foundation
import SwiftData

/// #262 — Category Intelligence Stage 2: the durable records the later stages learn from and review.
///
/// These are local records about categories, not a second ledger. Nothing here is counted in
/// totals, monthly accounts, budgets, trends or transfers: a candidate is a review artifact, and a
/// rule only ever proposes a category for a movement that is written through `TransactionManagement`
/// like any other.
///
/// Scope is the part that must not be fudged. A rule is either user-wide or tied to one account, and
/// an account-scoped rule without an account is not a rule anyone can apply. The initialisers refuse
/// that combination rather than storing a record that cannot be read back deterministically.

/// Where a rule came from, so a rule the person wrote can be told apart from one learned from their
/// corrections. Never inferred: a rule records what created it.
enum CategoryRuleProvenance: String, CaseIterable, Sendable {
    /// The person stated the rule.
    case userDefined
    /// Learned from a correction the person made to a suggested category.
    case learnedFromCorrection
    /// Learned from categories already on recorded movements.
    case learnedFromHistory
}

/// A rule's reach. User-wide rules apply to every account; account rules apply to one.
enum CategoryRuleScope: String, CaseIterable, Sendable {
    case user
    case account
}

/// The lifecycle of a suggestion. `pending` is the only state a review surface offers a decision on;
/// the rest are terminal until a later stage defines reopening.
enum CategorySuggestionStatus: String, CaseIterable, Sendable {
    case pending
    case accepted
    case rejected
    case superseded
    case failed
}

enum CategoryIntelligenceError: Error, Equatable {
    case accountRequiredForAccountScope
    case accountNotAllowedForUserScope
    case patternRequired
    /// A restored rule named a scope this build does not know.
    case scopeUnknown(String)
    /// A restored rule named a provenance this build does not know.
    case provenanceUnknown(String)
}

/// A learned or stated rule: when a movement looks like this, file it under that category.
@Model
final class CategoryRuleRecord {
    @Attribute(.unique) var id: UUID
    var scopeRawValue: String
    /// Set only for an account-scoped rule. Nil for a user-wide one.
    var accountID: UUID?
    /// The movement kind the rule applies to. A rule never spans kinds: income and expense are
    /// matched and filed differently, and a rule that claimed both could not be explained.
    var transactionKindRawValue: String
    /// The normalised match pattern. Normalisation is the caller's, so two spellings of the same
    /// merchant land on the same string before they reach here.
    var matchPattern: String
    var targetCategoryID: UUID
    var isEnabled: Bool
    var provenanceRawValue: String
    /// Canonical JSON evidence for a learned rule: what was seen, how often, and what the person did.
    /// Nil for a rule the person wrote.
    var evidenceJSON: String?
    /// A suppressed rule is kept rather than deleted, so the same learning cannot quietly recreate it.
    var isSuppressed: Bool
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        scope: CategoryRuleScope,
        accountID: UUID? = nil,
        transactionKindRawValue: String,
        matchPattern: String,
        targetCategoryID: UUID,
        isEnabled: Bool = true,
        provenance: CategoryRuleProvenance,
        evidenceJSON: String? = nil,
        isSuppressed: Bool = false,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) throws {
        guard !matchPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CategoryIntelligenceError.patternRequired
        }
        switch scope {
        case .account:
            guard accountID != nil else { throw CategoryIntelligenceError.accountRequiredForAccountScope }
        case .user:
            guard accountID == nil else { throw CategoryIntelligenceError.accountNotAllowedForUserScope }
        }
        self.id = id
        self.scopeRawValue = scope.rawValue
        self.accountID = accountID
        self.transactionKindRawValue = transactionKindRawValue
        self.matchPattern = matchPattern
        self.targetCategoryID = targetCategoryID
        self.isEnabled = isEnabled
        self.provenanceRawValue = provenance.rawValue
        self.evidenceJSON = evidenceJSON
        self.isSuppressed = isSuppressed
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// A movement that has been read but not yet written: the review artifact a suggestion is made about.
///
/// It carries explicit validated fields rather than an opaque blob, so a review surface can show what
/// will be recorded without re-reading the source, and so approval writes the same values it showed.
/// It is not a transaction: `committedTransactionID` is nil until `TransactionManagement` has written
/// one, and only then does the link point at a canonical record.
@Model
final class CategoryCandidateRecord {
    @Attribute(.unique) var id: UUID
    var transactionKindRawValue: String
    var amountCanonical: String
    var currencyCode: String
    var dateISO: String
    var descriptionText: String
    var accountID: UUID?
    /// Where the candidate came from, as canonical JSON: the batch and row, or the surface that
    /// offered it. Never the source file's contents.
    var sourceContextJSON: String?
    /// The canonical transaction written when the candidate was approved. Nil while pending.
    var committedTransactionID: UUID?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        transactionKindRawValue: String,
        amountCanonical: String,
        currencyCode: String,
        dateISO: String,
        descriptionText: String,
        accountID: UUID? = nil,
        sourceContextJSON: String? = nil,
        committedTransactionID: UUID? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.transactionKindRawValue = transactionKindRawValue
        self.amountCanonical = amountCanonical
        self.currencyCode = currencyCode
        self.dateISO = dateISO
        self.descriptionText = descriptionText
        self.accountID = accountID
        self.sourceContextJSON = sourceContextJSON
        self.committedTransactionID = committedTransactionID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// A proposed category for a candidate, and the person's decision about it.
///
/// `operationID` is the identity a retry is matched on: applying the same decision twice with the same
/// operation ID is one operation, not two, which is what stops a retry creating a second transaction.
@Model
final class CategorySuggestionRecord {
    @Attribute(.unique) var id: UUID
    /// The candidate this suggestion is about. Two suggestions for one candidate are two opinions,
    /// and the person's decision picks between them.
    var candidateID: UUID
    /// The category being proposed, when an existing one fits.
    var proposedCategoryID: UUID?
    /// A name for a category that does not exist yet. Never both this and `proposedCategoryID`.
    var proposedNewCategoryName: String?
    /// Why the suggestion was made, as canonical JSON. Shown to the person, never parsed as a rule.
    var evidenceJSON: String?
    var confidenceBandRawValue: String
    var statusRawValue: String
    /// The identity of the decision operation, so a retry is recognised rather than repeated.
    var operationID: UUID
    /// The canonical transaction the decision produced, when it produced one.
    var committedTransactionID: UUID?
    /// A failure the person should be able to see, kept on the record rather than only in a log.
    var outcomeErrorText: String?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        candidateID: UUID,
        proposedCategoryID: UUID? = nil,
        proposedNewCategoryName: String? = nil,
        evidenceJSON: String? = nil,
        confidenceBandRawValue: String,
        status: CategorySuggestionStatus = .pending,
        operationID: UUID = UUID(),
        committedTransactionID: UUID? = nil,
        outcomeErrorText: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.candidateID = candidateID
        self.proposedCategoryID = proposedCategoryID
        self.proposedNewCategoryName = proposedNewCategoryName
        self.evidenceJSON = evidenceJSON
        self.confidenceBandRawValue = confidenceBandRawValue
        self.statusRawValue = status.rawValue
        self.operationID = operationID
        self.committedTransactionID = committedTransactionID
        self.outcomeErrorText = outcomeErrorText
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
