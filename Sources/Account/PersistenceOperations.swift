import Foundation
import SwiftData

enum PersistenceOperationError: Error, Equatable {
    case commitmentNotFound
    case categoryNotFound
    case categoryHasActiveCommitments
    case pauseRequiresRecurringCommitment
    case invalidPauseInterval
    case workingEntryNotFound
}

struct PauseIntervalValue: Equatable, Sendable {
    let id: UUID
    let startDate: CivilDate
    /// Exclusive end date; nil represents an open pause.
    let endDate: CivilDate?

    init(
        id: UUID = UUID(),
        startDate: CivilDate,
        endDate: CivilDate? = nil
    ) throws {
        if let endDate, endDate <= startDate {
            throw PersistenceOperationError.invalidPauseInterval
        }
        self.init(uncheckedID: id, startDate: startDate, endDate: endDate)
    }

    fileprivate init(uncheckedID id: UUID, startDate: CivilDate, endDate: CivilDate?) {
        self.id = id
        self.startDate = startDate
        self.endDate = endDate
    }
}

enum PauseIntervalNormalizer {
    /// Consolidates overlapping and touching half-open intervals deterministically.
    static func normalize(_ intervals: [PauseIntervalValue]) -> [PauseIntervalValue] {
        let sorted = intervals.sorted {
            if $0.startDate != $1.startDate {
                return $0.startDate < $1.startDate
            }
            switch ($0.endDate, $1.endDate) {
            case (nil, nil):
                return $0.id.uuidString < $1.id.uuidString
            case (nil, _):
                return false
            case (_, nil):
                return true
            case let (lhs?, rhs?):
                if lhs != rhs { return lhs < rhs }
                return $0.id.uuidString < $1.id.uuidString
            }
        }

        var result: [PauseIntervalValue] = []
        for next in sorted {
            guard let current = result.last else {
                result.append(next)
                continue
            }

            let overlapsOrTouches: Bool
            if let currentEnd = current.endDate {
                overlapsOrTouches = next.startDate <= currentEnd
            } else {
                overlapsOrTouches = true
            }
            guard overlapsOrTouches else {
                result.append(next)
                continue
            }

            let mergedEnd: CivilDate?
            switch (current.endDate, next.endDate) {
            case (nil, _), (_, nil):
                mergedEnd = nil
            case let (currentEnd?, nextEnd?):
                mergedEnd = max(currentEnd, nextEnd)
            }

            result[result.count - 1] = PauseIntervalValue(
                uncheckedID: current.id,
                startDate: current.startDate,
                endDate: mergedEnd
            )
        }
        return result
    }
}

/// Small transactional operations shared by the commitment and account flows.
/// The caller owns the ModelContext and invokes these operations on the main actor.
@MainActor
enum AccountPersistenceOperations {
    static func saveAnswer(
        entryID: UUID,
        answer: AccountAnswer,
        note: String?,
        in context: ModelContext,
        savedAt: Date = .now
    ) throws {
        try context.transaction {
            let descriptor = FetchDescriptor<WorkingAccountEntryRecord>(
                predicate: #Predicate { $0.id == entryID }
            )
            guard let entry = try context.fetch(descriptor).first else {
                throw PersistenceOperationError.workingEntryNotFound
            }
            entry.answerRawValue = answer.rawValue
            entry.note = note
            entry.lastSavedAt = savedAt
        }
    }

    /// Explicit deletion removes unfinished entries in the same transaction.
    /// Completed snapshots are independent records and are deliberately untouched.
    static func deleteCommitment(
        id: UUID,
        in context: ModelContext
    ) throws {
        try context.transaction {
            let commitmentDescriptor = FetchDescriptor<CommitmentRecord>(
                predicate: #Predicate { $0.id == id }
            )
            guard let commitment = try context.fetch(commitmentDescriptor).first else {
                throw PersistenceOperationError.commitmentNotFound
            }

            let inProgressDescriptor = FetchDescriptor<WorkingAccountRecord>(
                predicate: #Predicate { $0.statusRawValue == "inProgress" }
            )
            let inProgressAccountIDs = Set(try context.fetch(inProgressDescriptor).map(\\.id))
            let entryDescriptor = FetchDescriptor<WorkingAccountEntryRecord>(
                predicate: #Predicate { $0.commitmentID == id }
            )
            for entry in try context.fetch(entryDescriptor)
            where inProgressAccountIDs.contains(entry.workingAccountID) {
                context.delete(entry)
            }

            let pauseDescriptor = FetchDescriptor<CommitmentPauseIntervalRecord>(
                predicate: #Predicate { $0.commitmentID == id }
            )
            for pause in try context.fetch(pauseDescriptor) {
                context.delete(pause)
            }
            context.delete(commitment)
        }
    }

    /// Active commitments must be explicitly reassigned before category deletion.
    static func deleteCategory(
        id: UUID,
        in context: ModelContext
    ) throws {
        try context.transaction {
            let categoryDescriptor = FetchDescriptor<CategoryRecord>(
                predicate: #Predicate { $0.id == id }
            )
            guard let category = try context.fetch(categoryDescriptor).first else {
                throw PersistenceOperationError.categoryNotFound
            }

            let activeCommitmentDescriptor = FetchDescriptor<CommitmentRecord>(
                predicate: #Predicate {
                    $0.categoryID == id && $0.effectiveEndDateISO == nil
                }
            )
            guard try context.fetch(activeCommitmentDescriptor).isEmpty else {
                throw PersistenceOperationError.categoryHasActiveCommitments
            }
            context.delete(category)
        }
    }

    /// Replaces a recurring commitment's stored pauses with their normalized form.
    static func replacePauseIntervals(
        for commitmentID: UUID,
        with intervals: [PauseIntervalValue],
        in context: ModelContext
    ) throws {
        let normalized = PauseIntervalNormalizer.normalize(intervals)
        try context.transaction {
            let commitmentDescriptor = FetchDescriptor<CommitmentRecord>(
                predicate: #Predicate { $0.id == commitmentID }
            )
            guard let commitment = try context.fetch(commitmentDescriptor).first else {
                throw PersistenceOperationError.commitmentNotFound
            }
            guard commitment.kindRawValue == CommitmentKind.recurring.rawValue else {
                throw PersistenceOperationError.pauseRequiresRecurringCommitment
            }

            let pauseDescriptor = FetchDescriptor<CommitmentPauseIntervalRecord>(
                predicate: #Predicate { $0.commitmentID == commitmentID }
            )
            for pause in try context.fetch(pauseDescriptor) {
                context.delete(pause)
            }
            for interval in normalized {
                context.insert(
                    CommitmentPauseIntervalRecord(
                        id: interval.id,
                        commitmentID: commitmentID,
                        startDateISO: interval.startDate.iso8601,
                        endDateISO: interval.endDate?.iso8601
                    )
                )
            }
        }
    }
}
