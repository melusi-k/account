import Foundation
import SwiftData

// FIN-10 (issue #85): the monthly accountability review. It reads what the period planned and what
// it recorded, presents them side by side, and lets the user say in their own words why a line came
// out the way it did. Two rules govern this file:
//
// 1. Nothing is inferred. A line with no explanation says nothing about why; there is no default
//    text, no suggested reason and no judgement (PRD-002 rule 4.4 and #75's guardrails).
// 2. A completed review is history. Its lines and its explanations are frozen into the snapshot at
//    completion and are never recomputed or rewritten afterwards.

/// Which part of the month a line belongs to.
enum ReviewSectionKind: String, Codable, Equatable, Sendable, CaseIterable {
    case income
    case commitments
    case categories
    case savings

    var title: String {
        switch self {
        case .income: return "Income"
        case .commitments: return "Commitments"
        case .categories: return "Spending by category"
        case .savings: return "Savings"
        }
    }
}

/// Whether a section could be stated at all. `notConfigured` is a fact about the record, not a zero:
/// savings reads this way until FIN-11 adds goals, and the section says so instead of showing R0.
enum ReviewSectionState: String, Codable, Equatable, Sendable {
    case stated
    case notConfigured
}

/// One line of the review. `planned` is what the period expected, `actual` is what it recorded, and
/// each stays in its own field: they are never netted into one figure. `sourceIDs` names the records
/// the two numbers came from, so every line can be traced back.
struct ReviewLine: Equatable, Identifiable, Sendable {
    var key: String
    var title: String
    var currencyCode: String?
    var planned: Decimal?
    var actual: Decimal?
    /// What the line's own records say about it, e.g. "paid", "partiallyPaid", "due".
    var state: String
    var sourceIDs: [UUID]
    /// What the user wrote about this line, in their words. Nil when they have not written anything,
    /// which is a real answer and never replaced with an inferred reason.
    var explanation: String?
    /// The balance carried into this period for this line (FIN-12), nil when nothing carried.
    var carriedIn: Decimal? = nil
    /// The balance left when the period closes, nil when the line has neither a plan nor a carry.
    var closing: Decimal? = nil
    /// #286: how many of this line's payments carry proof, counted when the review is built. Nil on a
    /// line that has no payments to carry any, so "no proof" and "nothing to prove" stay different
    /// facts. This is a count of files, never a verdict on the payment: a line with proof is not a
    /// line that is more paid.
    var evidenceCount: Int? = nil

    var id: String { key }
}

/// One section of the review, with the reasons its figures are incomplete when they are.
struct ReviewSection: Equatable, Identifiable, Sendable {
    var kind: ReviewSectionKind
    var state: ReviewSectionState
    var lines: [ReviewLine]
    /// Why a section cannot be stated, e.g. nothing is configured for it yet.
    var note: String?
    /// Figures this section cannot produce, carried verbatim from the layer that owns them.
    var gaps: [String]

    var id: String { kind.rawValue }
    var title: String { kind.title }
}

/// One period's review, computed from the records and never stored in this shape.
struct MonthlyReview: Equatable, Sendable {
    var periodStartISO: String
    var periodEndISO: String
    var sections: [ReviewSection]

    var lines: [ReviewLine] { sections.flatMap(\.lines) }
    var gaps: [String] { sections.flatMap(\.gaps) }
    var isComplete: Bool { gaps.isEmpty }
}

/// The frozen form of a review, written into a completed period. Typed and versioned, never an
/// untyped dictionary: a stored review has to keep decoding years from now.
struct MonthlyReviewPayloadV1: Codable, Equatable, Sendable {
    struct Line: Codable, Equatable, Sendable {
        let key: String
        let title: String
        let currencyCode: String?
        let planned: String?
        let actual: String?
        let state: String
        let sourceIDs: [String]
        let explanation: String?
        /// #286: the proof count as it stood when the period was completed. Optional so a payload
        /// written before this field decodes with it absent, and absent is shown as not recorded
        /// rather than as zero.
        let evidenceCount: Int?
    }

    struct Section: Codable, Equatable, Sendable {
        let kind: String
        let title: String
        let state: String
        let note: String?
        let gaps: [String]
        let lines: [Line]
    }

    let formatVersion: Int
    let periodStartISO: String
    let periodEndISO: String
    let sections: [Section]
}

/// The user's explanation for one review line, while the period is still open. One row per line: the
/// unique key is the period lineage and the line key, so a line cannot collect two explanations.
@Model
final class ReviewExplanationRecord {
    @Attribute(.unique) var id: UUID
    @Attribute(.unique) var explanationKey: String
    var periodLineageKey: String
    var periodStartISO: String
    var periodEndISO: String
    var lineKey: String
    var explanationText: String
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        periodLineageKey: String,
        periodStartISO: String,
        periodEndISO: String,
        lineKey: String,
        explanationText: String,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.periodLineageKey = periodLineageKey
        self.periodStartISO = periodStartISO
        self.periodEndISO = periodEndISO
        self.lineKey = lineKey
        self.explanationKey = "\(periodLineageKey)|\(lineKey)"
        self.explanationText = explanationText
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// A review frozen at completion, one per completed snapshot. There is no update path: a completed
/// period's review is read-only, and the amendment flow is what changes history (BL-05).
@Model
final class CompletedReviewRecord {
    @Attribute(.unique) var id: UUID
    @Attribute(.unique) var snapshotID: UUID
    var periodLineageKey: String
    var periodStartISO: String
    var periodEndISO: String
    var completedAt: Date
    var reviewFormatVersion: Int
    var payloadJSON: String

    init(
        id: UUID = UUID(),
        snapshotID: UUID,
        periodLineageKey: String,
        periodStartISO: String,
        periodEndISO: String,
        completedAt: Date,
        reviewFormatVersion: Int = 1,
        payloadJSON: String
    ) {
        self.id = id
        self.snapshotID = snapshotID
        self.periodLineageKey = periodLineageKey
        self.periodStartISO = periodStartISO
        self.periodEndISO = periodEndISO
        self.completedAt = completedAt
        self.reviewFormatVersion = reviewFormatVersion
        self.payloadJSON = payloadJSON
    }
}
