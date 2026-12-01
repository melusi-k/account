import Foundation
import SwiftData

enum CommitmentStatusFilter: String, CaseIterable, Sendable {
    case all
    case active
    case ended
}

enum CommitmentKindFilter: String, CaseIterable, Sendable {
    case all
    case onceOff
    case recurring
}

/// The commitments-list presentation state (AC-048). Grouping is on by default;
/// sorting uses the shared preference that the monthly walkthrough also applies.
struct CommitmentListQuery: Equatable, Sendable {
    var searchText: String = ""
    var categoryID: UUID? = nil
    var kindFilter: CommitmentKindFilter = .all
    var statusFilter: CommitmentStatusFilter = .active
    var groupingEnabled: Bool = true
    var sort: CommitmentSortPreference = .alphabetical

    var hasActiveFilters: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || categoryID != nil
            || kindFilter != .all
            || statusFilter != .active
    }
}

struct CommitmentListItem: Equatable, Sendable, Identifiable {
    let id: UUID
    let name: String
    let categoryID: UUID
    let categoryName: String
    let kind: CommitmentKind
    let isEnded: Bool
    let createdAt: Date
    /// Once-off due date, or the recurring first due date (schedule anchor).
    let dueDate: CivilDate?
    let activationDate: CivilDate?
    let frequency: RecurrenceFrequency?
    let amountCanonical: String?
    let currencyCode: String?
}

struct CommitmentListGroup: Equatable, Sendable, Identifiable {
    /// The category id, or the fallback group id for items whose category is missing.
    let id: UUID
    let name: String
    let items: [CommitmentListItem]
}

/// Pure list/search/filter/sort/group logic. Deterministic and independent of SwiftUI,
/// so presentation can never change eligibility (AC-021b, AC-048).
enum CommitmentListQueryEngine {
    /// Deterministic id for the group of items whose category no longer exists.
    static let fallbackGroupID = UUID(uuid: (0xC0, 0xFF, 0xEE, 0x00, 0x00, 0x00, 0x40, 0x00,
                                             0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF))

    static func makeItems(
        commitments: [CommitmentRecord],
        categories: [CategoryRecord]
    ) -> [CommitmentListItem] {
        let namesByID = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name) })
        return commitments.map { record in
            CommitmentListItem(
                id: record.id,
                name: record.name,
                categoryID: record.categoryID,
                categoryName: namesByID[record.categoryID] ?? "Deleted category",
                kind: CommitmentKind(rawValue: record.kindRawValue) ?? .onceOff,
                isEnded: record.isEnded,
                createdAt: record.createdAt,
                dueDate: record.dueDateISO.flatMap { try? CivilDate(iso8601: $0) },
                activationDate: record.activationDateISO.flatMap { try? CivilDate(iso8601: $0) },
                frequency: record.recurrenceFrequencyRawValue.flatMap { RecurrenceFrequency(rawValue: $0) },
                amountCanonical: record.amountCanonical,
                currencyCode: record.currencyCode
            )
        }
    }

    /// Applies search, category/kind/status filters and the selected sort. The result is
    /// stable and independent of the input order (Decision 104 tie-break).
    static func filteredItems(
        _ items: [CommitmentListItem],
        query: CommitmentListQuery
    ) -> [CommitmentListItem] {
        let search = query.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = items.filter { item in
            if !search.isEmpty,
               item.name.range(of: search, options: [.caseInsensitive]) == nil {
                return false
            }
            if let categoryID = query.categoryID, item.categoryID != categoryID {
                return false
            }
            switch query.kindFilter {
            case .all: break
            case .onceOff: if item.kind != .onceOff { return false }
            case .recurring: if item.kind != .recurring { return false }
            }
            switch query.statusFilter {
            case .all: break
            case .active: if item.isEnded { return false }
            case .ended: if !item.isEnded { return false }
            }
            return true
        }

        let sortItems = filtered.map {
            CommitmentSortItem(id: $0.id, name: $0.name, createdAt: $0.createdAt, dueDate: $0.dueDate)
        }
        let orderedIDs = CommitmentOrdering.sorted(sortItems, by: query.sort).map(\.id)
        let itemsByID = Dictionary(uniqueKeysWithValues: filtered.map { ($0.id, $0) })
        return orderedIDs.compactMap { itemsByID[$0] }
    }

    /// Groups items by category: starters in their fixed order, then custom categories
    /// A to Z ignoring case, then a final group for items whose category was deleted.
    /// Empty groups are dropped. Used when grouping is enabled.
    static func grouped(
        _ items: [CommitmentListItem],
        categories: [CategoryRecord]
    ) -> [CommitmentListGroup] {
        let orderedCategories = categories.sorted { lhs, rhs in
            let lhsIndex = lhs.canonicalKey.flatMap {
                StarterCategories.order.firstIndex(of: $0)
            }
            let rhsIndex = rhs.canonicalKey.flatMap {
                StarterCategories.order.firstIndex(of: $0)
            }
            switch (lhsIndex, rhsIndex) {
            case let (l?, r?):
                if l != r { return l < r }
                return lhs.id.uuidString < rhs.id.uuidString
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil):
                let byName = lhs.name.compare(rhs.name, options: [.caseInsensitive])
                if byName != .orderedSame { return byName == .orderedAscending }
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        }

        var groups: [CommitmentListGroup] = []
        for category in orderedCategories {
            let categoryItems = items.filter { $0.categoryID == category.id }
            if !categoryItems.isEmpty {
                groups.append(CommitmentListGroup(id: category.id, name: category.name, items: categoryItems))
            }
        }
        let knownIDs = Set(categories.map(\.id))
        let orphans = items.filter { !knownIDs.contains($0.categoryID) }
        if !orphans.isEmpty {
            groups.append(CommitmentListGroup(id: fallbackGroupID, name: "Deleted category", items: orphans))
        }
        return groups
    }
}
