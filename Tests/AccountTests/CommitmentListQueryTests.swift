import Foundation
import SwiftData
import Testing
@testable import Account

struct CommitmentListQueryTests {
    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    /// Deterministic test UUIDs without force unwrapping.
    private func uuid(_ tag: UInt8) -> UUID {
        UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, tag))
    }

    private func category(_ tag: UInt8, name: String, key: String? = nil, created: TimeInterval = 0) -> CategoryRecord {
        CategoryRecord(
            id: uuid(tag),
            kindRawValue: key == nil ? "custom" : "starter",
            canonicalKey: key,
            name: name,
            createdAt: Date(timeIntervalSince1970: created),
            updatedAt: Date(timeIntervalSince1970: created)
        )
    }

    private func item(
        _ name: String,
        categoryTag: UInt8,
        kind: CommitmentKind = .onceOff,
        ended: Bool = false,
        created: TimeInterval = 0,
        due: String? = nil,
        tag: UInt8
    ) throws -> CommitmentListItem {
        CommitmentListItem(
            id: uuid(tag),
            name: name,
            categoryID: uuid(categoryTag),
            categoryName: "x",
            kind: kind,
            isEnded: ended,
            createdAt: Date(timeIntervalSince1970: created),
            dueDate: try due.map { try date($0) },
            activationDate: nil,
            frequency: nil,
            amountCanonical: nil,
            currencyCode: nil
        )
    }

    @Test("AC-048 search matches names case-insensitively and filters narrow by category, kind and status")
    func searchAndFilters() throws {
        let items = [
            try item("Rent", categoryTag: 1, tag: 11),
            try item("Car insurance", categoryTag: 2, kind: .recurring, tag: 12),
            try item("Car wash", categoryTag: 2, ended: true, tag: 13)
        ]

        // Search is case-insensitive; the default status filter keeps ended records out.
        var query = CommitmentListQuery(searchText: "car")
        #expect(CommitmentListQueryEngine.filteredItems(items, query: query).map(\.name) == ["Car insurance"])

        #expect(CommitmentListQueryEngine.filteredItems(items, query: CommitmentListQuery()).map(\.name) == ["Car insurance", "Rent"])

        query = CommitmentListQuery(categoryID: uuid(2), statusFilter: .all)
        #expect(CommitmentListQueryEngine.filteredItems(items, query: query).map(\.name) == ["Car insurance", "Car wash"])

        query = CommitmentListQuery(kindFilter: .recurring, statusFilter: .all)
        #expect(CommitmentListQueryEngine.filteredItems(items, query: query).map(\.name) == ["Car insurance"])

        query = CommitmentListQuery(statusFilter: .ended)
        #expect(CommitmentListQueryEngine.filteredItems(items, query: query).map(\.name) == ["Car wash"])
    }

    @Test("AC-048 alphabetical, due-date and recently-added sorting are available and stable")
    func sorting() throws {
        let items = [
            try item("zebra", categoryTag: 1, created: 100, due: "2027-01-10", tag: 21),
            try item("Alpha", categoryTag: 1, created: 300, tag: 22),
            try item("Beta", categoryTag: 1, created: 200, due: "2027-01-05", tag: 23)
        ]

        #expect(CommitmentListQueryEngine.filteredItems(
            items, query: CommitmentListQuery(sort: .alphabetical)
        ).map(\.name) == ["Alpha", "Beta", "zebra"])
        // Undated records sort after dated ones when sorting by due date.
        #expect(CommitmentListQueryEngine.filteredItems(
            items, query: CommitmentListQuery(sort: .dueDate)
        ).map(\.name) == ["Beta", "zebra", "Alpha"])
        #expect(CommitmentListQueryEngine.filteredItems(
            items, query: CommitmentListQuery(sort: .recentlyAdded)
        ).map(\.name) == ["Alpha", "Beta", "zebra"])
    }

    @Test("AC-048 grouping orders starters first, customs A to Z, and drops empty groups")
    func grouping() throws {
        let categories = [
            category(2, name: "Car", key: "car"),
            category(1, name: "Household", key: "household"),
            category(3, name: "Pets")
        ]
        let items = [
            try item("Rent", categoryTag: 1, tag: 31),
            try item("Insurance", categoryTag: 2, tag: 32),
            try item("Dog food", categoryTag: 3, tag: 33),
            try item("Old phone", categoryTag: 4, tag: 34)
        ]

        let groups = CommitmentListQueryEngine.grouped(items, categories: categories)
        #expect(groups.map(\.name) == ["Household", "Car", "Pets", "Deleted category"])
        #expect(groups.last?.id == CommitmentListQueryEngine.fallbackGroupID)
        #expect(groups.first?.items.map(\.name) == ["Rent"])
    }

    @Test("AC-021b search and filters never change how items sort within the result")
    func filtersDoNotChangeOrdering() throws {
        let items = [
            try item("Rent", categoryTag: 1, created: 100, due: "2027-01-25", tag: 41),
            try item("rent top-up", categoryTag: 1, created: 90, due: "2027-01-25", tag: 42),
            try item("Car", categoryTag: 1, created: 300, due: "2027-01-05", tag: 43)
        ]
        let full = CommitmentListQueryEngine.filteredItems(
            items, query: CommitmentListQuery(statusFilter: .all, sort: .dueDate)
        )
        let searched = CommitmentListQueryEngine.filteredItems(
            items, query: CommitmentListQuery(searchText: "rent", statusFilter: .all, sort: .dueDate)
        )
        // Equal due dates: name A-Z ignoring case, then oldest-added first (Decision 104).
        #expect(full.map(\.name) == ["Car", "Rent", "rent top-up"])
        #expect(searched.map(\.name) == ["Rent", "rent top-up"])
    }

    @Test("Filtered-empty is detectable so the list can show its reset state")
    func filteredEmptyDetection() throws {
        var query = CommitmentListQuery(searchText: "nothing matches")
        #expect(query.hasActiveFilters)
        #expect(CommitmentListQueryEngine.filteredItems([], query: query).isEmpty)
        query = CommitmentListQuery()
        #expect(!query.hasActiveFilters)
    }
}
