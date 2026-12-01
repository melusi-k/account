import Foundation

/// The list and monthly-walkthrough sort preferences (Decisions 83 and 86).
enum CommitmentSortPreference: Equatable, Sendable, CaseIterable {
    case alphabetical
    case dueDate
    case recentlyAdded
}

/// The fields the sort needs, kept apart from SwiftData so ordering stays pure and testable.
struct CommitmentSortItem: Equatable, Sendable {
    let id: UUID
    let name: String
    let createdAt: Date
    let dueDate: CivilDate?
}

enum CommitmentOrdering {
    /// Sorts by the selected preference. Items that compare equal on that preference are
    /// ordered by name A to Z ignoring case (Decision 104), then oldest-added first. The final
    /// id comparison is an implementation guard so identical name and creation time still
    /// give one repeatable order. The result never depends on the input order.
    static func sorted(
        _ items: [CommitmentSortItem],
        by preference: CommitmentSortPreference
    ) -> [CommitmentSortItem] {
        items.sorted { precedes($0, $1, by: preference) }
    }

    static func precedes(
        _ lhs: CommitmentSortItem,
        _ rhs: CommitmentSortItem,
        by preference: CommitmentSortPreference
    ) -> Bool {
        let primary = comparePrimary(lhs, rhs, by: preference)
        if primary != .orderedSame { return primary == .orderedAscending }

        let byName = compareNames(lhs, rhs)
        if byName != .orderedSame { return byName == .orderedAscending }

        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func comparePrimary(
        _ lhs: CommitmentSortItem,
        _ rhs: CommitmentSortItem,
        by preference: CommitmentSortPreference
    ) -> ComparisonResult {
        switch preference {
        case .alphabetical:
            return compareNames(lhs, rhs)
        case .dueDate:
            switch (lhs.dueDate, rhs.dueDate) {
            case let (left?, right?):
                return left == right ? .orderedSame : (left < right ? .orderedAscending : .orderedDescending)
            case (nil, nil): return .orderedSame
            case (_?, nil): return .orderedAscending
            case (nil, _?): return .orderedDescending
            }
        case .recentlyAdded:
            // Newest first.
            if lhs.createdAt == rhs.createdAt { return .orderedSame }
            return lhs.createdAt > rhs.createdAt ? .orderedAscending : .orderedDescending
        }
    }

    /// Non-localized, case-insensitive comparison, so the order does not depend on device locale.
    private static func compareNames(_ lhs: CommitmentSortItem, _ rhs: CommitmentSortItem) -> ComparisonResult {
        lhs.name.compare(rhs.name, options: [.caseInsensitive])
    }
}
