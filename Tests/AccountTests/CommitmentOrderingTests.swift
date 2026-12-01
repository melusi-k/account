import Foundation
import Testing
@testable import Account

struct CommitmentOrderingTests {
    private func item(
        _ name: String,
        created: TimeInterval,
        due: String? = nil,
        id: String = UUID().uuidString
    ) throws -> CommitmentSortItem {
        CommitmentSortItem(
            id: UUID(uuidString: id)!,
            name: name,
            createdAt: Date(timeIntervalSince1970: created),
            dueDate: try due.map { try CivilDate(iso8601: $0) }
        )
    }

    private func permutations<T>(_ values: [T]) -> [[T]] {
        guard values.count > 1 else { return [values] }
        var result: [[T]] = []
        for index in values.indices {
            var rest = values
            let head = rest.remove(at: index)
            for tail in permutations(rest) { result.append([head] + tail) }
        }
        return result
    }

    @Test("AC-021b AC-048 equal due dates order by name ignoring case, then oldest-added")
    func equalDueDatesUseNameThenOldestAdded() throws {
        let rent = try item("Rent", created: 300, due: "2027-01-25", id: "00000000-0000-0000-0000-000000000001")
        let insuranceNew = try item("insurance", created: 200, due: "2027-01-25", id: "00000000-0000-0000-0000-000000000002")
        let insuranceOld = try item("Insurance", created: 100, due: "2027-01-25", id: "00000000-0000-0000-0000-000000000003")
        let earlier = try item("Zebra", created: 400, due: "2027-01-10", id: "00000000-0000-0000-0000-000000000004")
        let undated = try item("Alpha", created: 50, due: nil, id: "00000000-0000-0000-0000-000000000005")

        let sorted = CommitmentOrdering.sorted(
            [rent, insuranceNew, undated, earlier, insuranceOld],
            by: .dueDate
        )
        #expect(sorted.map(\.id) == [earlier.id, insuranceOld.id, insuranceNew.id, rent.id, undated.id])
    }

    @Test("AC-048 alphabetical ties fall back to oldest-added")
    func alphabeticalTiesUseOldestAdded() throws {
        let newer = try item("Gym", created: 200, id: "00000000-0000-0000-0000-000000000011")
        let older = try item("gym", created: 100, id: "00000000-0000-0000-0000-000000000012")
        let other = try item("Bills", created: 300, id: "00000000-0000-0000-0000-000000000013")
        let sorted = CommitmentOrdering.sorted([newer, older, other], by: .alphabetical)
        #expect(sorted.map(\.id) == [other.id, older.id, newer.id])
    }

    @Test("AC-048 recently-added puts newest first and ties go by name")
    func recentlyAddedTiesUseName() throws {
        let newest = try item("Zed", created: 500, id: "00000000-0000-0000-0000-000000000021")
        let tieB = try item("b", created: 400, id: "00000000-0000-0000-0000-000000000022")
        let tieA = try item("A", created: 400, id: "00000000-0000-0000-0000-000000000023")
        let sorted = CommitmentOrdering.sorted([tieB, newest, tieA], by: .recentlyAdded)
        #expect(sorted.map(\.id) == [newest.id, tieA.id, tieB.id])
    }

    @Test("AC-021b AC-048 every input order gives the same output for every preference")
    func outputIsIndependentOfInputOrder() throws {
        let items = [
            try item("Rent", created: 100, due: "2027-01-25", id: "00000000-0000-0000-0000-000000000031"),
            try item("rent", created: 100, due: "2027-01-25", id: "00000000-0000-0000-0000-000000000032"),
            try item("Rent", created: 90, due: "2027-01-25", id: "00000000-0000-0000-0000-000000000033"),
            try item("Car", created: 100, due: nil, id: "00000000-0000-0000-0000-000000000034")
        ]
        for preference in CommitmentSortPreference.allCases {
            let expected = CommitmentOrdering.sorted(items, by: preference)
            for order in permutations(items) {
                #expect(CommitmentOrdering.sorted(order, by: preference) == expected)
            }
            #expect(CommitmentOrdering.sorted(expected, by: preference) == expected)
        }
    }
}
