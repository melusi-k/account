import Foundation
import SwiftData

// FIN-11 (issue #86): savings goals. A goal is an intention, not a movement: the money that moves is
// a contribution, and a contribution is an ordinary expense in a savings category with the goal it
// belongs to named on it. Nothing here stores a progress figure, because a stored figure is a second
// answer to a question the register already answers, and the two drift the moment one edit is missed.

/// An optional intended saving target. Every figure on it is optional: an open-ended goal with no
/// amount and no date is a real goal, shown without a percentage rather than with a made-up one.
@Model
final class SavingsGoalRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    /// The amount the user is saving toward, nil for a goal with no target.
    var targetAmountCanonical: String?
    /// The currency of the target. Nil exactly when there is no target amount.
    var currencyCode: String?
    /// The date the user is aiming for, nil for a goal with no date.
    var targetDateISO: String?
    /// A goal the user has put away. Archived goals keep their contributions readable.
    var isArchived: Bool
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        targetAmountCanonical: String? = nil,
        currencyCode: String? = nil,
        targetDateISO: String? = nil,
        isArchived: Bool = false,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.targetAmountCanonical = targetAmountCanonical
        self.currencyCode = currencyCode
        self.targetDateISO = targetDateISO
        self.isArchived = isArchived
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// The target as a decimal amount, nil when there is none or it cannot be read. A target that
    /// cannot be read is not silently treated as met.
    var targetAmount: DecimalAmount? {
        guard let canonical = targetAmountCanonical,
              let code = currencyCode
        else { return nil }
        return try? DecimalAmount(value: canonical, currencyCode: code)
    }
}
