import Foundation
import SwiftData

enum PersistenceOperationError: Error, Equatable {
    case commitmentNotFound
    case categoryNotFound
    case categoryHasActiveCommitments
    case pauseRequiresRecurringCommitment
    case invalidPauseInterval
    case workingEntryNotFound
    case workingAccountNotInProgress
    case invalidPeriodRange
    case duplicateInProgressAccounts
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
    /// Creates or resumes work only when the caller supplies at least one eligible
    /// commitment. Eligibility itself belongs to the BL-02 calendar engine.
    static func startOrResumeWorkingAccount(
        calendarIdentity: String = "primary",
        periodStartDate: CivilDate,
        periodEndDate: CivilDate,
        eligibleCommitmentIDs: [UUID],
        in context: ModelContext,
        startedAt: Date = .now
    ) throws -> WorkingAccountRecord? {
        guard periodStartDate <= periodEndDate else {
            throw PersistenceOperationError.invalidPeriodRange
        }
        let uniqueCommitmentIDs = Set(eligibleCommitmentIDs)
        guard !uniqueCommitmentIDs.isEmpty else { return nil }

        let startISO = periodStartDate.iso8601
        let endISO = periodEndDate.iso8601
        let lineageKey = WorkingAccountRecord.makePeriodLineageKey(
            calendarIdentity: calendarIdentity,
            startDateISO: startISO,
            endDateISO: endISO
        )

        var resolvedWorkingAccount: WorkingAccountRecord?
        try context.transaction {
            let workingDescriptor = FetchDescriptor<WorkingAccountRecord>(
                predicate: #Predicate {
                    $0.periodLineageKey == lineageKey && $0.statusRawValue == "inProgress"
                }
            )
            let activeWorkingAccounts = try context.fetch(workingDescriptor)
            guard activeWorkingAccounts.count <= 1 else {
                throw PersistenceOperationError.duplicateInProgressAccounts
            }
            if let existing = activeWorkingAccounts.first {
                try reconcileEntriesInCurrentTransaction(
                    for: existing,
                    eligibleCommitmentIDs: uniqueCommitmentIDs,
                    in: context
                )
                existing.updatedAt = startedAt
                resolvedWorkingAccount = existing
                return
            }

            let snapshotDescriptor = FetchDescriptor<CompletedAccountSnapshotRecord>(
                predicate: #Predicate { $0.periodLineageKey == lineageKey }
            )
            let latestSnapshot = try context.fetch(snapshotDescriptor).max {
                $0.versionNumber < $1.versionNumber
            }
            let nextVersion = (latestSnapshot?.versionNumber ?? 0) + 1
            let workingAccount = WorkingAccountRecord(
                calendarIdentity: calendarIdentity,
                periodStartDateISO: startISO,
                periodEndDateISO: endISO,
                versionNumber: nextVersion,
                parentSnapshotID: latestSnapshot?.id,
                startedAt: startedAt,
                updatedAt: startedAt
            )
            context.insert(workingAccount)
            for commitmentID in uniqueCommitmentIDs {
                context.insert(
                    WorkingAccountEntryRecord(
                        workingAccountID: workingAccount.id,
                        commitmentID: commitmentID
                    )
                )
            }
            resolvedWorkingAccount = workingAccount
        }
        return resolvedWorkingAccount
    }

    /// Reconciles the eligible set without losing answers for entries that remain eligible.
    static func reconcileEntries(
        for workingAccount: WorkingAccountRecord,
        eligibleCommitmentIDs: Set<UUID>,
        in context: ModelContext
    ) throws {
        try context.transaction {
            try reconcileEntriesInCurrentTransaction(
                for: workingAccount,
                eligibleCommitmentIDs: eligibleCommitmentIDs,
                in: context
            )
        }
    }

    private static func reconcileEntriesInCurrentTransaction(
        for workingAccount: WorkingAccountRecord,
        eligibleCommitmentIDs: Set<UUID>,
        in context: ModelContext
    ) throws {
        guard workingAccount.statusRawValue == "inProgress" else {
            throw PersistenceOperationError.workingAccountNotInProgress
        }

        let workingAccountID = workingAccount.id
        let descriptor = FetchDescriptor<WorkingAccountEntryRecord>(
            predicate: #Predicate { $0.workingAccountID == workingAccountID }
        )
        let existingEntries = try context.fetch(descriptor)
        let existingIDs = Set(existingEntries.map(\.commitmentID))

        for entry in existingEntries where !eligibleCommitmentIDs.contains(entry.commitmentID) {
            context.delete(entry)
        }
        for commitmentID in eligibleCommitmentIDs.subtracting(existingIDs) {
            context.insert(
                WorkingAccountEntryRecord(
                    workingAccountID: workingAccount.id,
                    commitmentID: commitmentID
                )
            )
        }
    }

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
            let entryWorkingAccountID = entry.workingAccountID
            let accountDescriptor = FetchDescriptor<WorkingAccountRecord>(
                predicate: #Predicate { $0.id == entryWorkingAccountID }
            )
            guard let workingAccount = try context.fetch(accountDescriptor).first,
                  workingAccount.statusRawValue == "inProgress" else {
                throw PersistenceOperationError.workingAccountNotInProgress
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
            let inProgressAccountIDs = Set(try context.fetch(inProgressDescriptor).map(\.id))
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
