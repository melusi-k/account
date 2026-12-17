import Foundation
import SwiftData

enum CommitmentManagementError: Error, Equatable {
    case commitmentNotFound
    case categoryNotFound
    case starterCategoryIsReadOnly
    case invalidDraft
    case possibleDuplicate(existingNames: [String])
    case dueDateInCompletedPeriod(periodStartISO: String, periodEndISO: String)
    case carryForwardRequiresOnceOffOriginal
    case originalMissingDueDate
    case unsavedChangesMustBeSaved
    case notARecurringCommitment
    case notAScheduledOccurrence
    case occurrenceAlreadyPassed
    case commitmentAlreadyPaused
    case commitmentNotPaused
    case commitmentEnded
}

/// The four fixed starter categories, seeded deterministically (AC-005).
/// Nonisolated so pure list logic can use the canonical order without the main actor.
enum StarterCategories {
    static let order = ["household", "car", "groceries", "financial"]
    static let names: [String: String] = [
        "household": "Household",
        "car": "Car",
        "groceries": "Groceries",
        "financial": "Financial"
    ]

    static func id(forKey key: String) -> UUID? {
        switch key {
        case "household":
            return UUID(uuid: (0xC0, 0xFF, 0xEE, 0x00, 0x00, 0x00, 0x40, 0x00,
                               0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01))
        case "car":
            return UUID(uuid: (0xC0, 0xFF, 0xEE, 0x00, 0x00, 0x00, 0x40, 0x00,
                               0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02))
        case "groceries":
            return UUID(uuid: (0xC0, 0xFF, 0xEE, 0x00, 0x00, 0x00, 0x40, 0x00,
                               0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x03))
        case "financial":
            return UUID(uuid: (0xC0, 0xFF, 0xEE, 0x00, 0x00, 0x00, 0x40, 0x00,
                               0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04))
        default:
            return nil
        }
    }
}

/// Commitment lifecycle operations: create, edit, end, category management and the
/// reconciliation of unfinished accounts after those changes (AC-005-AC-011, AC-015).
/// The caller owns the ModelContext; operations are transactional and atomic.
@MainActor
enum CommitmentManagement {
    /// Seeds the four starter categories once; existing starters are never duplicated.
    static func seedStarterCategoriesIfNeeded(in context: ModelContext) throws {
        let existing = try context.fetch(FetchDescriptor<CategoryRecord>())
        let existingKeys = Set(existing.compactMap(\.canonicalKey))
        try context.transaction {
            for key in StarterCategories.order where !existingKeys.contains(key) {
                guard let id = StarterCategories.id(forKey: key),
                      let name = StarterCategories.names[key] else { continue }
                context.insert(CategoryRecord(
                    id: id,
                    kindRawValue: "starter",
                    canonicalKey: key,
                    name: name
                ))
            }
        }
    }

    // MARK: Create

    /// Creates a commitment atomically. A once-off due date inside an already completed
    /// period is rejected (AC-006); possible duplicates warn but never block (AC-008).
    /// The record and the reconciliation of unfinished accounts commit in ONE
    /// transaction, so a failed reconciliation rolls the creation back too: the caller
    /// can never report a failure after the commitment has already persisted.
    @discardableResult
    static func createCommitment(
        _ validated: ValidatedCommitment,
        allowDuplicate: Bool = false,
        accountingDay: Int,
        in context: ModelContext,
        now: Date = .now
    ) throws -> CommitmentRecord {
        try requireCategory(id: validated.categoryID, in: context)
        if !allowDuplicate {
            let duplicates = try activeDuplicateNames(matching: validated.name, excluding: nil, in: context)
            if !duplicates.isEmpty {
                throw CommitmentManagementError.possibleDuplicate(existingNames: duplicates)
            }
        }
        if validated.kind == .onceOff {
            try requireOpenPeriod(forDueDate: validated.dueDate, accountingDay: accountingDay, in: context)
        }

        try requireCleanContext(context)
        var created: CommitmentRecord?
        try context.transaction {
            do {
                let record = CommitmentRecord(
                    name: validated.name,
                    categoryID: validated.categoryID,
                    kindRawValue: validated.kind.rawValue,
                    createdAt: now,
                    updatedAt: now
                )
                apply(validated, to: record)
                context.insert(record)
                // A commitment that is already eligible in an open period joins that period's
                // unfinished account as an unanswered entry (Decision 10, AC-021a case 3).
                try reconcileInProgressAccountsInCurrentTransaction(for: record, pauses: [], in: context)
                created = record
            } catch {
                // A throw inside context.transaction does not roll back on this
                // platform, so discard the uncommitted insert explicitly.
                context.rollback()
                throw error
            }
        }
        guard let created else {
            throw CommitmentManagementError.invalidDraft
        }
        return created
    }

    // MARK: Edit

    /// Applies validated edits and reconciles unfinished accounts in one transaction,
    /// so an edit that removes eligibility removes the working entry while answers and
    /// notes on still-eligible entries are preserved (AC-010), and a failed
    /// reconciliation rolls the edit back with it.
    static func updateCommitment(
        id: UUID,
        with validated: ValidatedCommitment,
        allowDuplicate: Bool = false,
        in context: ModelContext,
        now: Date = .now
    ) throws {
        try requireCategory(id: validated.categoryID, in: context)
        if !allowDuplicate {
            let duplicates = try activeDuplicateNames(matching: validated.name, excluding: id, in: context)
            if !duplicates.isEmpty {
                throw CommitmentManagementError.possibleDuplicate(existingNames: duplicates)
            }
        }

        // Reconciliation uses the pause values in effect after the edit: converting to
        // a once-off deletes the pause history, so its schedule sees none.
        let pausesAfterEdit = validated.kind == .onceOff
            ? []
            : try storedPauseValues(for: id, in: context)
        try requireCleanContext(context)
        let commitmentID = id
        try context.transaction {
            // Reads first: a throw inside context.transaction does not discard
            // pending changes on this platform, so the mutation block below is
            // wrapped in do/catch plus context.rollback().
            let descriptor = FetchDescriptor<CommitmentRecord>(
                predicate: #Predicate { $0.id == commitmentID }
            )
            guard let record = try context.fetch(descriptor).first else {
                throw CommitmentManagementError.commitmentNotFound
            }
            var pausesToDelete: [CommitmentPauseIntervalRecord] = []
            if validated.kind == .onceOff {
                // A record that is no longer recurring keeps no pause history.
                let pauseDescriptor = FetchDescriptor<CommitmentPauseIntervalRecord>(
                    predicate: #Predicate { $0.commitmentID == commitmentID }
                )
                pausesToDelete = try context.fetch(pauseDescriptor)
            }
            do {
                apply(validated, to: record)
                record.updatedAt = now
                for pause in pausesToDelete {
                    context.delete(pause)
                }
                // The edit and the reconciliation of unfinished accounts commit together
                // (AC-010, AC-021a): if reconciliation fails, the edit rolls back too.
                try reconcileInProgressAccountsInCurrentTransaction(for: record, pauses: pausesAfterEdit, in: context)
            } catch {
                context.rollback()
                throw error
            }
        }
    }

    // MARK: End

    /// Ends a commitment on the effective end date. An open pause is closed at the end
    /// date (AC-015); a pause starting on or after the end date can never affect
    /// eligibility and is removed. Earlier eligible occurrences in an unfinished
    /// period stay eligible through reconciliation (AC-016).
    static func endCommitment(
        id: UUID,
        effectiveEndDate: CivilDate,
        in context: ModelContext,
        now: Date = .now
    ) throws {
        try requireCleanContext(context)
        let commitmentID = id
        try context.transaction {
            let descriptor = FetchDescriptor<CommitmentRecord>(
                predicate: #Predicate { $0.id == commitmentID }
            )
            guard let record = try context.fetch(descriptor).first else {
                throw CommitmentManagementError.commitmentNotFound
            }
            do {
                let pauses = try applyEndInCurrentTransaction(
                    record,
                    effectiveEndDate: effectiveEndDate,
                    in: context,
                    now: now
                )
                // Ending and the reconciliation of unfinished accounts commit together
                // (AC-016): if reconciliation fails, the commitment stays active.
                try reconcileInProgressAccountsInCurrentTransaction(for: record, pauses: pauses, in: context)
            } catch {
                context.rollback()
                throw error
            }
        }
    }

    /// Creates the user-confirmed carry-forward replacement and ends the original in ONE
    /// transaction (Decision 6, AC-023): both commit or neither persists, so a failure
    /// can never leave the replacement active next to an original the user believes was
    /// closed. Carry-forward is a once-off concept: the original must be a once-off with
    /// a due date, and it ends on that due date.
    ///
    /// SwiftData's transaction closure alone does not discard pending changes on
    /// failure on the supported CI runtime. Require a clean context before mutation;
    /// reject rather than save or discard unrelated pending user edits. Explicit
    /// rollback then applies only to changes made by this operation.
    @discardableResult
    static func carryForwardCommitment(
        _ validated: ValidatedCommitment,
        allowDuplicate: Bool = false,
        endingOriginalID: UUID,
        accountingDay: Int,
        in context: ModelContext,
        now: Date = .now
    ) throws -> CommitmentRecord {
        try requireCategory(id: validated.categoryID, in: context)
        if !allowDuplicate {
            let duplicates = try activeDuplicateNames(matching: validated.name, excluding: endingOriginalID, in: context)
            if !duplicates.isEmpty {
                throw CommitmentManagementError.possibleDuplicate(existingNames: duplicates)
            }
        }
        if validated.kind == .onceOff {
            try requireOpenPeriod(forDueDate: validated.dueDate, accountingDay: accountingDay, in: context)
        }

        try requireCleanContext(context)
        let originalID = endingOriginalID
        var created: CommitmentRecord?
        try context.transaction {
            // The clean-context precondition ensures rollback cannot discard
            // unrelated edits.
            do {
                let record = CommitmentRecord(
                    name: validated.name,
                    categoryID: validated.categoryID,
                    kindRawValue: validated.kind.rawValue,
                    createdAt: now,
                    updatedAt: now
                )
                apply(validated, to: record)
                context.insert(record)

                let originalDescriptor = FetchDescriptor<CommitmentRecord>(
                    predicate: #Predicate { $0.id == originalID }
                )
                guard let original = try context.fetch(originalDescriptor).first else {
                    throw CommitmentManagementError.commitmentNotFound
                }
                guard original.kindRawValue == CommitmentKind.onceOff.rawValue else {
                    throw CommitmentManagementError.carryForwardRequiresOnceOffOriginal
                }
                guard let dueISO = original.dueDateISO,
                      let dueDate = try? CivilDate(iso8601: dueISO) else {
                    throw CommitmentManagementError.originalMissingDueDate
                }

                let originalPauses = try applyEndInCurrentTransaction(
                    original,
                    effectiveEndDate: dueDate,
                    in: context,
                    now: now
                )
                try reconcileInProgressAccountsInCurrentTransaction(for: record, pauses: [], in: context)
                try reconcileInProgressAccountsInCurrentTransaction(for: original, pauses: originalPauses, in: context)
                created = record
            } catch {
                context.rollback()
                throw error
            }
        }
        guard let created else {
            throw CommitmentManagementError.invalidDraft
        }
        return created
    }

    /// Ends the record and settles its pauses inside the caller's transaction, returning
    /// the pause values in effect after the change: an open pause closes at the end date
    /// (AC-015); a pause starting on or after the end date can never affect eligibility
    /// and is removed.
    private static func applyEndInCurrentTransaction(
        _ record: CommitmentRecord,
        effectiveEndDate: CivilDate,
        in context: ModelContext,
        now: Date
    ) throws -> [PauseIntervalValue] {
        let endISO = effectiveEndDate.iso8601
        let commitmentID = record.id
        // Read the pauses before mutating anything: a throw after the first mutation
        // cannot be rolled back by context.transaction on this platform.
        let pauseDescriptor = FetchDescriptor<CommitmentPauseIntervalRecord>(
            predicate: #Predicate { $0.commitmentID == commitmentID }
        )
        let storedPauses = try context.fetch(pauseDescriptor)
        record.effectiveEndDateISO = endISO
        record.updatedAt = now

        var pauses: [PauseIntervalValue] = []
        for pause in storedPauses {
            if pause.endDateISO == nil {
                if let start = try? CivilDate(iso8601: pause.startDateISO), start < effectiveEndDate {
                    pause.endDateISO = endISO
                } else {
                    context.delete(pause)
                    continue
                }
            }
            if let start = try? CivilDate(iso8601: pause.startDateISO),
               let value = try? PauseIntervalValue(
                   id: pause.id,
                   startDate: start,
                   endDate: pause.endDateISO.flatMap { try? CivilDate(iso8601: $0) }
               ) {
                pauses.append(value)
            }
        }
        return pauses
    }

    // MARK: Categories

    @discardableResult
    static func createCustomCategory(name: String, in context: ModelContext, now: Date = .now) throws -> CategoryRecord {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CommitmentManagementError.invalidDraft
        }
        var created: CategoryRecord?
        try context.transaction {
            let category = CategoryRecord(
                kindRawValue: "custom",
                canonicalKey: nil,
                name: trimmed,
                createdAt: now,
                updatedAt: now
            )
            context.insert(category)
            created = category
        }
        guard let created else {
            throw CommitmentManagementError.invalidDraft
        }
        return created
    }

    /// Renames a custom category. Starter categories keep their fixed names.
    static func renameCategory(id: UUID, to newName: String, in context: ModelContext, now: Date = .now) throws {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CommitmentManagementError.invalidDraft
        }
        let categoryID = id
        try context.transaction {
            let descriptor = FetchDescriptor<CategoryRecord>(
                predicate: #Predicate { $0.id == categoryID }
            )
            guard let category = try context.fetch(descriptor).first else {
                throw CommitmentManagementError.categoryNotFound
            }
            guard category.kindRawValue == "custom" else {
                throw CommitmentManagementError.starterCategoryIsReadOnly
            }
            category.name = trimmed
            category.updatedAt = now
        }
    }

    /// Reassigns active commitments to another category (AC-011). Ended commitments keep
    /// their historical category identity; completed snapshots always keep their label.
    @discardableResult
    static func reassignActiveCommitments(
        fromCategoryID: UUID,
        toCategoryID: UUID,
        in context: ModelContext,
        now: Date = .now
    ) throws -> Int {
        try requireCategory(id: toCategoryID, in: context)
        var moved = 0
        try context.transaction {
            let descriptor = FetchDescriptor<CommitmentRecord>(
                predicate: #Predicate {
                    $0.categoryID == fromCategoryID && $0.effectiveEndDateISO == nil
                }
            )
            for record in try context.fetch(descriptor) {
                record.categoryID = toCategoryID
                record.updatedAt = now
                moved += 1
            }
        }
        return moved
    }

    // MARK: Unfinished-account reconciliation

    /// Recomputes this commitment's eligibility for every in-progress working account.
    /// Entries that stay eligible keep their answer and note; entries that are no longer
    /// eligible are removed; a newly eligible commitment gets an unanswered entry.
    static func reconcileInProgressAccounts(forCommitmentID id: UUID, in context: ModelContext) throws {
        let commitmentID = id
        let commitmentDescriptor = FetchDescriptor<CommitmentRecord>(
            predicate: #Predicate { $0.id == commitmentID }
        )
        guard let commitment = try context.fetch(commitmentDescriptor).first else {
            throw CommitmentManagementError.commitmentNotFound
        }
        let pauses = try storedPauseValues(for: id, in: context)
        try context.transaction {
            try reconcileInProgressAccountsInCurrentTransaction(for: commitment, pauses: pauses, in: context)
        }
    }

    /// The reconciliation body, run inside the caller's transaction so a source change
    /// and its account reconciliation always commit or roll back together. `pauses`
    /// must be the values in effect after that change.
    private static func reconcileInProgressAccountsInCurrentTransaction(
        for commitment: CommitmentRecord,
        pauses: [PauseIntervalValue],
        in context: ModelContext
    ) throws {
        let commitmentID = commitment.id
        let schedule = scheduleValue(for: commitment, pauses: pauses)
        let inProgressDescriptor = FetchDescriptor<WorkingAccountRecord>(
            predicate: #Predicate { $0.statusRawValue == "inProgress" }
        )
        for account in try context.fetch(inProgressDescriptor) {
            guard let start = try? CivilDate(iso8601: account.periodStartDateISO),
                  let end = try? CivilDate(iso8601: account.periodEndDateISO),
                  let period = try? AccountingPeriod(startDate: start, endDate: end) else {
                continue
            }
            let eligibleDates = try schedule
                .flatMap { try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: $0, in: period) } ?? []

            let accountID = account.id
            let entryDescriptor = FetchDescriptor<WorkingAccountEntryRecord>(
                predicate: #Predicate {
                    $0.workingAccountID == accountID && $0.commitmentID == commitmentID
                }
            )
            let entries = try context.fetch(entryDescriptor)
            if eligibleDates.isEmpty {
                for entry in entries {
                    context.delete(entry)
                }
            } else if entries.isEmpty {
                context.insert(WorkingAccountEntryRecord(
                    workingAccountID: account.id,
                    commitmentID: commitment.id
                ))
            }
        }
    }

    // MARK: Pause and resume a whole commitment (AC-052)

    /// Pauses a recurring commitment from `startDate` (inclusive), open-ended. While the
    /// pause is open its occurrences are skipped; the commitment, its amounts and completed
    /// accounts stay as they were. An unfinished account re-evaluates eligibility in the
    /// same transaction (AC-016), so a period the pause empties no longer lists the
    /// commitment. Pausing a commitment that is already paused throws without changing
    /// anything: the quick action was based on stale state.
    static func pauseCommitment(
        id: UUID,
        from startDate: CivilDate,
        in context: ModelContext
    ) throws {
        try requireCleanContext(context)
        let commitmentID = id
        try context.transaction {
            let descriptor = FetchDescriptor<CommitmentRecord>(predicate: #Predicate { $0.id == commitmentID })
            guard let record = try context.fetch(descriptor).first else {
                throw CommitmentManagementError.commitmentNotFound
            }
            guard record.kindRawValue == CommitmentKind.recurring.rawValue else {
                throw CommitmentManagementError.notARecurringCommitment
            }
            guard !record.isEnded else {
                throw CommitmentManagementError.commitmentEnded
            }
            let stored = try storedPauseValues(for: commitmentID, in: context)
            if stored.contains(where: { $0.endDate == nil && $0.startDate <= startDate }) {
                throw CommitmentManagementError.commitmentAlreadyPaused
            }
            do {
                let value = try PauseIntervalValue(startDate: startDate)
                context.insert(CommitmentPauseIntervalRecord(
                    id: value.id,
                    commitmentID: commitmentID,
                    startDateISO: startDate.iso8601,
                    endDateISO: nil
                ))
                try reconcileInProgressAccountsInCurrentTransaction(
                    for: record, pauses: stored + [value], in: context
                )
            } catch {
                context.rollback()
                throw error
            }
        }
    }

    /// Resumes a paused commitment: its open pause closes at `endDate` (exclusive), so the
    /// commitment is active again on that date. Resuming no later than the pause started
    /// drops the pause instead: it never took effect. Resuming a commitment with no open
    /// pause throws without changing anything.
    static func resumeCommitment(
        id: UUID,
        on endDate: CivilDate,
        in context: ModelContext
    ) throws {
        try requireCleanContext(context)
        let commitmentID = id
        try context.transaction {
            let descriptor = FetchDescriptor<CommitmentRecord>(predicate: #Predicate { $0.id == commitmentID })
            guard let record = try context.fetch(descriptor).first else {
                throw CommitmentManagementError.commitmentNotFound
            }
            guard record.kindRawValue == CommitmentKind.recurring.rawValue else {
                throw CommitmentManagementError.notARecurringCommitment
            }
            let stored = try storedPauseValues(for: commitmentID, in: context)
            guard stored.contains(where: { $0.endDate == nil }) else {
                throw CommitmentManagementError.commitmentNotPaused
            }
            var remaining: [PauseIntervalValue] = []
            for value in stored {
                guard value.endDate == nil else {
                    remaining.append(value)
                    continue
                }
                if endDate > value.startDate {
                    remaining.append(try PauseIntervalValue(
                        id: value.id, startDate: value.startDate, endDate: endDate
                    ))
                }
                // endDate <= start: the pause never took effect, so it is dropped.
            }
            do {
                let pauseDescriptor = FetchDescriptor<CommitmentPauseIntervalRecord>(
                    predicate: #Predicate { $0.commitmentID == commitmentID }
                )
                for storedRecord in try context.fetch(pauseDescriptor) where storedRecord.endDateISO == nil {
                    if let start = try? CivilDate(iso8601: storedRecord.startDateISO), endDate > start {
                        storedRecord.endDateISO = endDate.iso8601
                    } else {
                        context.delete(storedRecord)
                    }
                }
                try reconcileInProgressAccountsInCurrentTransaction(
                    for: record, pauses: remaining, in: context
                )
            } catch {
                context.rollback()
                throw error
            }
        }
    }

    // MARK: Skip one occurrence

    /// Removes one scheduled occurrence from a recurring commitment's schedule. It is stored
    /// as a one-day pause interval, so nothing else changes: the commitment, its amounts and
    /// completed accounts stay as they were. An unfinished account re-evaluates eligibility
    /// in the same transaction (AC-016), so a period whose only occurrence was skipped no
    /// longer lists the commitment. Skipping an occurrence that is already skipped does nothing.
    static func skipOccurrence(
        commitmentID: UUID,
        on date: CivilDate,
        today: CivilDate,
        in context: ModelContext
    ) throws {
        try requireCleanContext(context)
        let id = commitmentID
        try context.transaction {
            let descriptor = FetchDescriptor<CommitmentRecord>(predicate: #Predicate { $0.id == id })
            guard let record = try context.fetch(descriptor).first else {
                throw CommitmentManagementError.commitmentNotFound
            }
            guard record.kindRawValue == CommitmentKind.recurring.rawValue else {
                throw CommitmentManagementError.notARecurringCommitment
            }
            guard date >= today else {
                throw CommitmentManagementError.occurrenceAlreadyPassed
            }
            let stored = try storedPauseValues(for: id, in: context)
            guard let first = try RecurringOccurrences.upcoming(
                for: record, pauses: stored, from: date, count: 1
            ).first, first.date == date, let next = date.addingDays(1) else {
                throw CommitmentManagementError.notAScheduledOccurrence
            }
            if first.isSkipped {
                return
            }
            do {
                let value = try PauseIntervalValue(startDate: date, endDate: next)
                context.insert(CommitmentPauseIntervalRecord(
                    id: value.id,
                    commitmentID: id,
                    startDateISO: date.iso8601,
                    endDateISO: next.iso8601
                ))
                try reconcileInProgressAccountsInCurrentTransaction(
                    for: record, pauses: stored + [value], in: context
                )
            } catch {
                context.rollback()
                throw error
            }
        }
    }

    /// Puts a skipped occurrence back on the schedule. Restoring one that is not skipped does nothing.
    static func restoreOccurrence(
        commitmentID: UUID,
        on date: CivilDate,
        in context: ModelContext
    ) throws {
        try requireCleanContext(context)
        let id = commitmentID
        try context.transaction {
            let descriptor = FetchDescriptor<CommitmentRecord>(predicate: #Predicate { $0.id == id })
            guard let record = try context.fetch(descriptor).first else {
                throw CommitmentManagementError.commitmentNotFound
            }
            guard let next = date.addingDays(1) else {
                throw CommitmentManagementError.notAScheduledOccurrence
            }
            let pauseDescriptor = FetchDescriptor<CommitmentPauseIntervalRecord>(
                predicate: #Predicate { $0.commitmentID == id }
            )
            let matches = try context.fetch(pauseDescriptor).filter {
                $0.startDateISO == date.iso8601 && $0.endDateISO == next.iso8601
            }
            if matches.isEmpty {
                return
            }
            let removed = Set(matches.map(\.id))
            let remaining = try storedPauseValues(for: id, in: context).filter { !removed.contains($0.id) }
            do {
                for match in matches {
                    context.delete(match)
                }
                try reconcileInProgressAccountsInCurrentTransaction(
                    for: record, pauses: remaining, in: context
                )
            } catch {
                context.rollback()
                throw error
            }
        }
    }

    // MARK: Eligibility bridge

    /// Builds the pure schedule value the BL-02 engine evaluates, or nil when the
    /// stored record is too incomplete to evaluate.
    static func scheduleValue(
        for commitment: CommitmentRecord,
        pauses: [PauseIntervalValue]
    ) -> CommitmentSchedule? {
        let endDate = commitment.effectiveEndDateISO.flatMap { try? CivilDate(iso8601: $0) }
        if commitment.kindRawValue == CommitmentKind.onceOff.rawValue {
            guard let dueISO = commitment.dueDateISO,
                  let dueDate = try? CivilDate(iso8601: dueISO) else { return nil }
            return CommitmentSchedule(kind: .onceOff(dueDate: dueDate), effectiveEndDate: endDate, pauses: pauses)
        }
        guard commitment.kindRawValue == CommitmentKind.recurring.rawValue,
              let anchorISO = commitment.recurrenceAnchorISO,
              let anchor = try? CivilDate(iso8601: anchorISO),
              let frequencyRaw = commitment.recurrenceFrequencyRawValue,
              let frequency = RecurrenceFrequency(rawValue: frequencyRaw),
              let activationISO = commitment.activationDateISO,
              let activation = try? CivilDate(iso8601: activationISO) else { return nil }
        // V1 stores interval 1 for every frequency; fortnightly is its own frequency,
        // so the engine steps it by two weeks. A stored interval above 1 multiplies
        // the frequency's base step, per the engine contract.
        let interval = commitment.recurrenceInterval ?? 1
        return CommitmentSchedule(
            kind: .recurring(
                anchorDate: anchor,
                frequency: frequency,
                interval: interval,
                activationDate: activation
            ),
            effectiveEndDate: endDate,
            pauses: pauses
        )
    }

    static func storedPauseValues(for commitmentID: UUID, in context: ModelContext) throws -> [PauseIntervalValue] {
        let descriptor = FetchDescriptor<CommitmentPauseIntervalRecord>(
            predicate: #Predicate { $0.commitmentID == commitmentID }
        )
        return try context.fetch(descriptor).compactMap { record in
            guard let start = try? CivilDate(iso8601: record.startDateISO) else { return nil }
            let end = record.endDateISO.flatMap { try? CivilDate(iso8601: $0) }
            return try? PauseIntervalValue(id: record.id, startDate: start, endDate: end)
        }
    }

    // MARK: Guards and lookups

    static func category(id: UUID, in context: ModelContext) throws -> CategoryRecord? {
        let categoryID = id
        let descriptor = FetchDescriptor<CategoryRecord>(
            predicate: #Predicate { $0.id == categoryID }
        )
        return try context.fetch(descriptor).first
    }

    /// SwiftData rollback is context-wide. Never silently save or discard pending
    /// edits belonging to another screen or operation.
    private static func requireCleanContext(_ context: ModelContext) throws {
        guard !context.hasChanges else {
            throw CommitmentManagementError.unsavedChangesMustBeSaved
        }
    }

    private static func requireCategory(id: UUID, in context: ModelContext) throws {
        guard try category(id: id, in: context) != nil else {
            throw CommitmentManagementError.categoryNotFound
        }
    }

    /// Active (not ended) commitments whose name is an exact or near duplicate (AC-008).
    /// Owner-set rule: a likely duplicate warns but never blocks; deliberate continuation
    /// always creates a separate commitment and records are never merged. Names are
    /// normalized (case, diacritic, whitespace and punctuation insensitive), then matched
    /// exactly or by Levenshtein distance: one edit for names up to six normalized
    /// characters, two edits for longer names.
    private static func activeDuplicateNames(
        matching name: String,
        excluding excludedID: UUID?,
        in context: ModelContext
    ) throws -> [String] {
        let descriptor = FetchDescriptor<CommitmentRecord>(
            predicate: #Predicate { $0.effectiveEndDateISO == nil }
        )
        let target = normalizeForDuplicateMatching(name)
        guard !target.isEmpty else { return [] }
        return try context.fetch(descriptor)
            .filter { record in
                guard record.id != excludedID else { return false }
                let candidate = normalizeForDuplicateMatching(record.name)
                guard !candidate.isEmpty else { return false }
                if candidate == target { return true }
                let allowedEdits = Swift.min(candidate.count, target.count) <= 6 ? 1 : 2
                return levenshteinDistance(candidate, target) <= allowedEdits
            }
            .map(\.name)
            .sorted()
    }

    /// Lowercased, diacritic-folded, alphanumeric-only form for duplicate matching (AC-008).
    private static func normalizeForDuplicateMatching(_ name: String) -> String {
        String(
            name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
                .filter { $0.isLetter || $0.isNumber }
        )
    }

    /// Two-row Levenshtein edit distance over Characters, used for AC-008 near-matching.
    private static func levenshteinDistance(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs)
        let b = Array(rhs)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for (row, charA) in a.enumerated() {
            current[0] = row + 1
            for (column, charB) in b.enumerated() {
                let substitution = previous[column] + (charA == charB ? 0 : 1)
                current[column + 1] = Swift.min(
                    previous[column + 1] + 1,
                    current[column] + 1,
                    substitution
                )
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// Blocks a once-off due date that falls in an already completed accounting period
    /// (AC-006). The period is derived from the due date, never from the creation date.
    private static func requireOpenPeriod(
        forDueDate dueDate: CivilDate,
        accountingDay: Int,
        in context: ModelContext
    ) throws {
        let period = try AccountingCalendarEngine.period(containing: dueDate, accountingDay: accountingDay)
        let lineageKey = WorkingAccountRecord.makePeriodLineageKey(
            calendarIdentity: "primary",
            startDateISO: period.startDate.iso8601,
            endDateISO: period.endDate.iso8601
        )
        let descriptor = FetchDescriptor<CompletedAccountSnapshotRecord>(
            predicate: #Predicate { $0.periodLineageKey == lineageKey }
        )
        guard try context.fetch(descriptor).isEmpty else {
            throw CommitmentManagementError.dueDateInCompletedPeriod(
                periodStartISO: period.startDate.iso8601,
                periodEndISO: period.endDate.iso8601
            )
        }
    }

    /// Maps validated form content onto a record. Recurring fields are cleared for
    /// once-off records and vice versa, so a kind change leaves no stale values.
    private static func apply(_ validated: ValidatedCommitment, to record: CommitmentRecord) {
        record.name = validated.name
        record.categoryID = validated.categoryID
        record.kindRawValue = validated.kind.rawValue
        record.amountCanonical = validated.amount?.canonicalValue
        record.currencyCode = validated.amount?.currencyCode
        record.note = validated.note
        switch validated.kind {
        case .onceOff:
            record.dueDateISO = validated.dueDate.iso8601
            record.activationDateISO = nil
            record.recurrenceFrequencyRawValue = nil
            record.recurrenceInterval = nil
            record.recurrenceAnchorISO = nil
            record.recurrenceAnchorDay = nil
            record.recurrenceAnchorMonth = nil
        case .recurring:
            record.dueDateISO = validated.dueDate.iso8601
            record.activationDateISO = validated.activationDate?.iso8601
            record.recurrenceFrequencyRawValue = validated.frequency?.rawValue
            record.recurrenceInterval = 1
            record.recurrenceAnchorISO = validated.dueDate.iso8601
            record.recurrenceAnchorDay = validated.dueDate.day
            record.recurrenceAnchorMonth = validated.dueDate.month
        }
    }
}

// MARK: - Daily capture (#158)

extension CommitmentManagement {
    /// Records a payment for one occurrence of a commitment, through the register's own path.
    ///
    /// `amount` nil means the occurrence's remaining amount. A smaller amount records a part
    /// payment, and the remainder stays outstanding on the same occurrence, because
    /// the occurrence's state is derived from what the register holds rather than stored beside it.
    /// A capture is an explicit answer about one occurrence, so the register's duplicate heuristic is
    /// not applied here: what stops a second payment is the occurrence's own state.
    @discardableResult
    static func recordOccurrencePayment(
        commitmentID: UUID,
        occurrenceOn date: CivilDate,
        amount requestedAmount: DecimalAmount?,
        financialCategoryID: UUID,
        paidOn: CivilDate,
        accountingDay: Int,
        in context: ModelContext
    ) throws -> TransactionRecord {
        try requireCleanContext(context)
        let id = commitmentID
        let descriptor = FetchDescriptor<CommitmentRecord>(predicate: #Predicate { $0.id == id })
        guard let record = try context.fetch(descriptor).first else {
            throw CommitmentOccurrenceCaptureError.commitmentNotFound
        }
        let state: CommitmentOccurrenceState
        if record.kindRawValue == CommitmentKind.onceOff.rawValue {
            guard !record.isEnded else { throw CommitmentOccurrenceCaptureError.commitmentEnded }
            let payments = try CommitmentPayments.linkedPaymentsThrough(paidOn, in: context)[id] ?? []
            guard let single = CommitmentOccurrenceLedger.onceOffState(for: record, payments: payments, through: paidOn),
                  single.date == date else { throw CommitmentOccurrenceCaptureError.occurrenceNotScheduled }
            state = single
        } else if record.kindRawValue == CommitmentKind.recurring.rawValue {
            let period = try TransactionRules.period(containing: date, accountingDay: accountingDay)
            let pauses = try storedPauseValues(for: id, in: context)
            let payments = try CommitmentPayments.linkedPayments(in: period, in: context)[id] ?? []
            let states = try CommitmentOccurrenceLedger.states(
                for: record, pauses: pauses, payments: payments, from: period.startDate, count: 31
            )
            guard let scheduled = states.first(where: { $0.date == date }) else {
                throw CommitmentOccurrenceCaptureError.occurrenceNotScheduled
            }
            state = scheduled
        } else {
            throw CommitmentOccurrenceCaptureError.occurrenceNotScheduled
        }
        guard !state.isSkipped else { throw CommitmentOccurrenceCaptureError.occurrenceIsSkipped }
        guard !state.isPaid else { throw CommitmentOccurrenceCaptureError.occurrenceAlreadyPaid }
        let amount: DecimalAmount
        if let requestedAmount {
            amount = requestedAmount
        } else if let outstanding = state.outstanding, let currency = state.amount?.currencyCode {
            amount = try DecimalAmount(value: NSDecimalNumber(decimal: outstanding).stringValue, currencyCode: currency)
        } else {
            throw CommitmentOccurrenceCaptureError.amountRequired
        }
        guard amount.decimalValue > 0 else { throw CommitmentOccurrenceCaptureError.amountNotPositive }
        if let stateAmount = state.amount {
            guard amount.currencyCode == stateAmount.currencyCode else {
                throw CommitmentOccurrenceCaptureError.currencyDoesNotMatchCommitment
            }
            guard let outstanding = state.outstanding, amount.decimalValue <= outstanding else {
                throw CommitmentOccurrenceCaptureError.amountBeyondOutstanding
            }
        }
        var draft = TransactionDraft()
        draft.kind = .expense
        draft.amount = amount
        draft.date = paidOn
        draft.descriptionText = record.name
        draft.categoryID = financialCategoryID
        draft.linkedCommitmentID = id
        return try TransactionManagement.create(
            draft,
            confirmDuplicate: true,
            accountingDay: accountingDay,
            in: context
        )
    }
}
