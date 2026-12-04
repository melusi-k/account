import Foundation

/// How one commitment compares between two completed periods.
enum CommitmentChange: Equatable, Sendable {
    /// Answered in both periods with the same answer.
    case same(AccountAnswer)
    /// Answered in both periods, differently.
    case changed(from: AccountAnswer, to: AccountAnswer)
    /// Only in the later period.
    case onlyInLater(AccountAnswer)
    /// Only in the earlier period.
    case onlyInEarlier(AccountAnswer)
}

struct CommitmentComparison: Equatable, Sendable, Identifiable {
    let commitmentID: UUID
    /// The name as of the later period when the commitment is in it, otherwise the earlier one.
    let commitmentName: String
    let change: CommitmentChange

    var id: UUID { commitmentID }
}

struct PeriodComparison: Equatable, Sendable {
    let earlierStartDateISO: String
    let laterStartDateISO: String
    /// Sorted by name, case-insensitively.
    let commitments: [CommitmentComparison]
    let earlierCounts: AnswerCounts
    let laterCounts: AnswerCounts

    var sameCount: Int { count { if case .same = $0 { return true } else { return false } } }
    var changedCount: Int { count { if case .changed = $0 { return true } else { return false } } }
    var onlyInLaterCount: Int { count { if case .onlyInLater = $0 { return true } else { return false } } }
    var onlyInEarlierCount: Int { count { if case .onlyInEarlier = $0 { return true } else { return false } } }

    private func count(_ matches: (CommitmentChange) -> Bool) -> Int {
        commitments.filter { matches($0.change) }.count
    }
}

/// Pure comparison of two completed periods. Reads values only; it never touches stored
/// accounts. Counts and plain differences only: no percentages, scores or rankings.
enum PeriodComparisonEngine {
    /// Compares two periods, whichever order they are passed in: the one that starts earlier is
    /// the earlier period.
    static func compare(_ first: TrendPeriod, _ second: TrendPeriod) -> PeriodComparison {
        let earlier = first.periodStartDateISO <= second.periodStartDateISO ? first : second
        let later = first.periodStartDateISO <= second.periodStartDateISO ? second : first

        let earlierByID = Dictionary(earlier.entries.map { ($0.commitmentID, $0) }) { _, newer in newer }
        let laterByID = Dictionary(later.entries.map { ($0.commitmentID, $0) }) { _, newer in newer }

        var comparisons: [CommitmentComparison] = []
        for (id, laterEntry) in laterByID {
            if let earlierEntry = earlierByID[id] {
                let change: CommitmentChange = earlierEntry.answer == laterEntry.answer
                    ? .same(laterEntry.answer)
                    : .changed(from: earlierEntry.answer, to: laterEntry.answer)
                comparisons.append(CommitmentComparison(
                    commitmentID: id,
                    commitmentName: laterEntry.commitmentName,
                    change: change
                ))
            } else {
                comparisons.append(CommitmentComparison(
                    commitmentID: id,
                    commitmentName: laterEntry.commitmentName,
                    change: .onlyInLater(laterEntry.answer)
                ))
            }
        }
        for (id, earlierEntry) in earlierByID where laterByID[id] == nil {
            comparisons.append(CommitmentComparison(
                commitmentID: id,
                commitmentName: earlierEntry.commitmentName,
                change: .onlyInEarlier(earlierEntry.answer)
            ))
        }
        comparisons.sort { lhs, rhs in
            let order = lhs.commitmentName.compare(rhs.commitmentName, options: [.caseInsensitive])
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.commitmentID.uuidString < rhs.commitmentID.uuidString
        }

        return PeriodComparison(
            earlierStartDateISO: earlier.periodStartDateISO,
            laterStartDateISO: later.periodStartDateISO,
            commitments: comparisons,
            earlierCounts: counts(of: earlier),
            laterCounts: counts(of: later)
        )
    }

    private static func counts(of period: TrendPeriod) -> AnswerCounts {
        var counts = AnswerCounts()
        for entry in period.entries { counts.add(entry.answer) }
        return counts
    }
}
