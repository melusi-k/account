import Foundation
import SwiftData

enum AccountHistoryStoreError: Error, Equatable {
    case workingAccountNotFound
    case snapshotNotFound
    case unansweredEntriesRemaining(Int)
    case accountAlreadyCompletedWithoutSnapshot
    case notLatestCompletedVersion(latestVersion: Int)
    case inconsistentAmendmentInProgress(amendmentVersion: Int, parentVersion: Int)
    case unsavedChangesMustBeSaved
}

/// A completed period whose stored dates cannot be read.
///
/// Its own type, with its own words: the alternative was to keep skipping the period, which took a
/// finished account out of Past accounts and left the list looking complete (#393).
enum PastAccountsReadError: Error, LocalizedError, Equatable {
    case unreadablePeriodDates(periodLineageKey: String)

    var errorDescription: String? {
        switch self {
        case .unreadablePeriodDates:
            // A computed reason is not a view literal, so it is not extracted automatically: the whole
            // sentence goes through an explicit key (AGENTS.md, Localisation).
            return String(localized: "A completed period's dates could not be read, so this list would have been incomplete.")
        }
    }
}

/// One row of Past Accounts: a period lineage's authoritative state.
struct PastAccountOverview: Equatable, Sendable, Identifiable {
    let id: UUID
    let periodLabel: String
    let periodStartDateISO: String
    let latestSnapshotID: UUID
    let latestVersionNumber: Int
    let completedAt: Date
    let amendmentInProgressAccountID: UUID?
    let amendmentInProgressVersion: Int?
    /// The working amendment's last-saved time, shown on the Past Accounts row (BL-05
    /// refinement 5.1).
    let amendmentLastSavedAt: Date?
}

/// Completed snapshots, version authority and amendment events (BL-05). Every write is
/// one SwiftData transaction: a completed version and its history become visible only
/// after the commit succeeds, so an interruption can never present a partially written
/// version as completed (contract section 4).
@MainActor
enum AccountHistoryStore {

    // MARK: Completion

    /// Atomically completes a working account into an immutable snapshot (AC-022,
    /// AC-025, AC-026). Blocked while any entry is unanswered. Idempotent: a retry after
    /// an interruption resolves to the already-created snapshot and never duplicates
    /// completion (contract section 4.7).
    @discardableResult
    static func complete(
        accountID: UUID,
        in context: ModelContext,
        now: Date = .now,
        conversion: CompletionConversion.Input? = nil
    ) throws -> CompletedAccountSnapshotRecord {
        let id = accountID
        let accounts = try context.fetch(FetchDescriptor<WorkingAccountRecord>(
            predicate: #Predicate { $0.id == id }
        ))
        guard let account = accounts.first else {
            throw AccountHistoryStoreError.workingAccountNotFound
        }

        // Idempotent retry: completion already committed.
        if let snapshotID = account.completedSnapshotID,
           let existing = try fetchSnapshot(id: snapshotID, in: context) {
            return existing
        }
        guard account.statusRawValue == "inProgress" else {
            throw AccountHistoryStoreError.accountAlreadyCompletedWithoutSnapshot
        }

        let entries = try MonthlyAccountStore.walkthroughEntries(
            for: accountID,
            sort: .alphabetical,
            in: context
        )
        let unanswered = entries.count(where: { $0.answer == nil })
        guard unanswered == 0 else {
            throw AccountHistoryStoreError.unansweredEntriesRemaining(unanswered)
        }

        let snapshotID = UUID()
        var parentEntryRows: [(commitmentID: UUID, name: String, answer: AccountAnswer, note: String?)] = []
        if let parentID = account.parentSnapshotID, let parent = try fetchSnapshot(id: parentID, in: context) {
            parentEntryRows = try snapshotEntryValues(snapshotID: parent.id, in: context)
        }

        // The amendment-history diff is computed and encoded before the first
        // mutation: a throw inside context.transaction does not roll back on this
        // platform, so nothing inside the transaction may throw on data.
        var fieldChangesJSON: String?
        if !parentEntryRows.isEmpty {
            let workingRows = entries.map { ($0.commitmentID, $0.answer, $0.note) }
            let changes = AccountHistoryEngine.diff(
                snapshotEntries: parentEntryRows,
                workingEntries: workingRows
            )
            if !changes.isEmpty {
                fieldChangesJSON = try AccountHistoryEngine.encodeFieldChanges(changes)
            }
        }

        // Currency conversion is frozen at completion (Decisions 19-23, 98, AC-027 to AC-031).
        // It is computed and encoded before the first mutation, like the diff above: nothing
        // inside the transaction may throw on data. Without an input (no primary currency)
        // no conversion fields are written.
        let conversionPlan = try conversion.map {
            try CompletionConversion.plan(entries: entries, input: $0, completedAt: now)
        }

        // FIN-10: the period's review is frozen with the snapshot, in the same transaction, so a
        // completed period's review is history from the moment it completes. It is computed and
        // encoded here, before the transaction opens, for the same reason as the diff above: nothing
        // inside the transaction may throw on data.
        let reviewPeriod = try AccountingPeriod(
            startDate: try CivilDate(iso8601: account.periodStartDateISO),
            endDate: try CivilDate(iso8601: account.periodEndDateISO)
        )
        let review = try MonthlyReviewEngine.review(
            period: reviewPeriod,
            today: CivilDate(localDate: now),
            in: context
        )
        let reviewPayloadJSON = try MonthlyReviewManagement.payloadJSON(for: review)

        // FIN-14 slice 2 (#89): the period's income, expense and allocation totals are frozen with it,
        // so a screen states them from the period itself instead of reading the live register. Computed
        // and encoded before the transaction opens, for the same reason as the diff above: nothing
        // inside the transaction may throw on data. A kind whose records could not all be read carries
        // no rows, and the screen says "not recorded" rather than a figure that leaves records out.
        let frozenTotalsJSON = try FrozenPeriodTotalsBuilder.totals(
            period: reviewPeriod,
            primaryCurrency: conversion?.targetCurrency,
            in: context
        ).canonicalJSON()

        // SwiftData transactions are context-wide. Refuse to commit unrelated pending
        // edits from another screen or operation; never save or roll them back implicitly.
        try requireCleanContext(context)
        try context.transaction {
            let snapshot = CompletedAccountSnapshotRecord(
                id: snapshotID,
                calendarIdentity: account.calendarIdentity,
                periodStartDateISO: account.periodStartDateISO,
                periodEndDateISO: account.periodEndDateISO,
                versionNumber: account.versionNumber,
                parentSnapshotID: account.parentSnapshotID,
                completedAt: now,
                sourceWorkingAccountID: account.id,
                totalSummaryCanonicalJSON: conversionPlan?.summaryJSON,
                frozenTotalsCanonicalJSON: frozenTotalsJSON
            )
            context.insert(snapshot)
            context.insert(MonthlyReviewManagement.frozenRecord(
                payloadJSON: reviewPayloadJSON,
                snapshotID: snapshotID,
                period: reviewPeriod,
                completedAt: now
            ))

            for entry in entries {
                guard let answer = entry.answer else { continue }
                let line = conversionPlan?.lines[entry.commitmentID]
                context.insert(CompletedAccountEntrySnapshotRecord(
                    snapshotID: snapshotID,
                    originalCommitmentID: entry.commitmentID,
                    commitmentName: entry.name,
                    commitmentKindRawValue: entry.kind.rawValue,
                    categoryID: entry.categoryID,
                    categoryLabel: entry.categoryName,
                    dueDateISO: entry.dueDate?.iso8601,
                    eligibleOccurrenceDatesJSON: occurrenceDatesJSON(entry.eligibleOccurrenceDates),
                    amountCanonical: entry.amountCanonical,
                    currencyCode: entry.currencyCode,
                    answerRawValue: answer.rawValue,
                    note: entry.note,
                    convertedAmountCanonical: line?.convertedCanonical,
                    targetCurrencyCode: line?.targetCurrency,
                    conversionEvidenceJSON: line?.evidenceJSON,
                    // Frozen: the ended state as it stood when this version completed.
                    sourceWasEndedAtCompletion: entry.isEnded
                ))
            }

            // Field-level amendment history, committed atomically with the new version.
            if let fieldChangesJSON {
                context.insert(AmendmentEventRecord(
                    periodLineageKey: account.periodLineageKey,
                    fromSnapshotID: account.parentSnapshotID,
                    toSnapshotID: snapshotID,
                    workingAccountID: account.id,
                    occurredAt: now,
                    fieldChangesJSON: fieldChangesJSON
                ))
            }

            account.statusRawValue = "completed"
            account.completedSnapshotID = snapshotID
            account.updatedAt = now
        }

        guard let snapshot = try fetchSnapshot(id: snapshotID, in: context) else {
            throw AccountHistoryStoreError.snapshotNotFound
        }
        return snapshot
    }

    // MARK: Reopen

    /// Creates or resumes the single unfinished amendment for a completed version
    /// (Decision 27, AC-025, contract section 2.4). Only the LATEST completed version of
    /// a lineage may be amended: reopening an older version is refused here in the store,
    /// so no path can fork the version lineage (a Version 1 reopen after Version 2 exists
    /// would otherwise try to create another Version 2). Repeated taps and retries return
    /// the same working amendment; the completed snapshot is never mutated. Working
    /// entries are seeded from the snapshot's answers and notes so the amendment starts
    /// from the recorded state.
    @discardableResult
    static func reopen(
        snapshotID: UUID,
        in context: ModelContext,
        now: Date = .now
    ) throws -> WorkingAccountRecord {
        guard let snapshot = try fetchSnapshot(id: snapshotID, in: context) else {
            throw AccountHistoryStoreError.snapshotNotFound
        }
        let lineageKey = snapshot.periodLineageKey
        let parentSnapshotID = snapshot.id

        let key = lineageKey
        let lineageVersions = try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>(
            predicate: #Predicate { $0.periodLineageKey == key }
        ))
        let latestVersion = lineageVersions.map(\.versionNumber).max() ?? snapshot.versionNumber
        guard snapshot.versionNumber >= latestVersion else {
            throw AccountHistoryStoreError.notLatestCompletedVersion(latestVersion: latestVersion)
        }

        // The transaction can commit every pending change in this ModelContext.
        // Require a clean context so reopening cannot save or discard unrelated edits.
        try requireCleanContext(context)
        var resolvedAmendment: WorkingAccountRecord?
        try context.transaction {
            let inProgress = try context.fetch(FetchDescriptor<WorkingAccountRecord>(
                predicate: #Predicate {
                    $0.periodLineageKey == lineageKey && $0.statusRawValue == "inProgress"
                }
            ))
            if inProgress.count > 1 {
                throw PersistenceOperationError.duplicateInProgressAccounts
            }
            if let existing = inProgress.first {
                // The resumable amendment must belong to THIS snapshot. An in-progress
                // amendment with any other parent is inconsistent state: returning it
                // would attach the new changes to the wrong version, so refuse.
                guard existing.parentSnapshotID == parentSnapshotID else {
                    throw AccountHistoryStoreError.inconsistentAmendmentInProgress(
                        amendmentVersion: existing.versionNumber,
                        parentVersion: snapshot.versionNumber
                    )
                }
                resolvedAmendment = existing
                return
            }

            // Read the snapshot's entries before the first mutation: a throw inside
            // context.transaction does not roll back on this platform, so nothing
            // below the insert may throw.
            let parentEntries = try context.fetch(FetchDescriptor<CompletedAccountEntrySnapshotRecord>(
                predicate: #Predicate { $0.snapshotID == parentSnapshotID }
            ))

            let amendment = WorkingAccountRecord(
                calendarIdentity: snapshot.calendarIdentity,
                periodStartDateISO: snapshot.periodStartDateISO,
                periodEndDateISO: snapshot.periodEndDateISO,
                versionNumber: snapshot.versionNumber + 1,
                statusRawValue: "inProgress",
                parentSnapshotID: snapshot.id,
                startedAt: now,
                updatedAt: now
            )
            context.insert(amendment)

            for parentEntry in parentEntries {
                context.insert(WorkingAccountEntryRecord(
                    workingAccountID: amendment.id,
                    commitmentID: parentEntry.originalCommitmentID,
                    answerRawValue: parentEntry.answerRawValue,
                    note: parentEntry.note,
                    lastSavedAt: now
                ))
            }
            resolvedAmendment = amendment
        }
        guard let amendment = resolvedAmendment else {
            throw AccountHistoryStoreError.workingAccountNotFound
        }
        return amendment
    }

    // MARK: Past Accounts

    /// One row per period lineage that has at least one completed version. The latest
    /// completed version stays identified as authoritative even while an amendment is
    /// unfinished; the amendment is surfaced separately (contract sections 1 and 5).
    static func pastAccountOverviews(in context: ModelContext) throws -> [PastAccountOverview] {
        let snapshots = try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>())
        let byLineage = Dictionary(grouping: snapshots, by: \.periodLineageKey)
        var overviews: [PastAccountOverview] = []
        for (lineageKey, lineageSnapshots) in byLineage {
            guard let latest = lineageSnapshots.max(by: { $0.versionNumber < $1.versionNumber }) else {
                continue
            }
            // A lineage whose stored dates cannot be read is reported, not skipped (#393). Skipping it
            // took a completed period out of this list and left the list looking complete, which is a
            // failed read wearing the face of a shorter history.
            let period: AccountingPeriod
            do {
                let start = try CivilDate(iso8601: latest.periodStartDateISO)
                let end = try CivilDate(iso8601: latest.periodEndDateISO)
                period = try AccountingPeriod(startDate: start, endDate: end)
            } catch {
                throw PastAccountsReadError.unreadablePeriodDates(periodLineageKey: lineageKey)
            }
            let amendment = try context.fetch(FetchDescriptor<WorkingAccountRecord>(
                predicate: #Predicate {
                    $0.periodLineageKey == lineageKey && $0.statusRawValue == "inProgress"
                }
            )).first
            overviews.append(PastAccountOverview(
                id: latest.id,
                periodLabel: MonthlyAccountEngine.periodLabel(period),
                periodStartDateISO: latest.periodStartDateISO,
                latestSnapshotID: latest.id,
                latestVersionNumber: latest.versionNumber,
                completedAt: latest.completedAt,
                amendmentInProgressAccountID: amendment?.id,
                amendmentInProgressVersion: amendment?.versionNumber,
                amendmentLastSavedAt: amendment?.updatedAt
            ))
        }
        return overviews.sorted { $0.periodStartDateISO > $1.periodStartDateISO }
    }

    /// All completed versions of a lineage, newest first, for version history.
    static func completedVersions(
        lineageKey: String,
        in context: ModelContext
    ) throws -> [CompletedAccountSnapshotRecord] {
        let key = lineageKey
        return try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>(
            predicate: #Predicate { $0.periodLineageKey == key }
        )).sorted { $0.versionNumber > $1.versionNumber }
    }

    static func snapshotEntries(
        snapshotID: UUID,
        in context: ModelContext
    ) throws -> [CompletedAccountEntrySnapshotRecord] {
        let id = snapshotID
        return try context.fetch(FetchDescriptor<CompletedAccountEntrySnapshotRecord>(
            predicate: #Predicate { $0.snapshotID == id }
        )).sorted {
            $0.commitmentName.compare($1.commitmentName, options: [.caseInsensitive]) == .orderedAscending
        }
    }

    // MARK: Amendment history

    static func amendmentEvents(
        lineageKey: String,
        in context: ModelContext
    ) throws -> [AmendmentEventRecord] {
        let key = lineageKey
        return try context.fetch(FetchDescriptor<AmendmentEventRecord>(
            predicate: #Predicate { $0.periodLineageKey == key }
        )).sorted { $0.occurredAt < $1.occurredAt }
    }

    /// The working amendment's current changes versus its parent snapshot, for the
    /// review step (contract section 4.2). Unsaved edits are never recorded as events.
    static func pendingChanges(
        workingAccountID: UUID,
        in context: ModelContext
    ) throws -> [AmendmentFieldChange] {
        let id = workingAccountID
        let accounts = try context.fetch(FetchDescriptor<WorkingAccountRecord>(
            predicate: #Predicate { $0.id == id }
        ))
        guard let account = accounts.first, let parentID = account.parentSnapshotID else {
            return []
        }
        let parentRows = try snapshotEntryValues(snapshotID: parentID, in: context)
        let entries = try MonthlyAccountStore.walkthroughEntries(for: id, sort: .alphabetical, in: context)
        return AccountHistoryEngine.diff(
            snapshotEntries: parentRows,
            workingEntries: entries.map { ($0.commitmentID, $0.answer, $0.note) }
        )
    }

    // MARK: Helpers

    static func fetchSnapshot(
        id: UUID,
        in context: ModelContext
    ) throws -> CompletedAccountSnapshotRecord? {
        let snapshotID = id
        return try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>(
            predicate: #Predicate { $0.id == snapshotID }
        )).first
    }

    private static func snapshotEntryValues(
        snapshotID: UUID,
        in context: ModelContext
    ) throws -> [(commitmentID: UUID, name: String, answer: AccountAnswer, note: String?)] {
        let rows = try snapshotEntries(snapshotID: snapshotID, in: context)
        return rows.compactMap { row in
            guard let answer = AccountAnswer(rawValue: row.answerRawValue) else { return nil }
            return (row.originalCommitmentID, row.commitmentName, answer, row.note)
        }
    }

    private static func requireCleanContext(_ context: ModelContext) throws {
        guard !context.hasChanges else {
            throw AccountHistoryStoreError.unsavedChangesMustBeSaved
        }
    }

    private static func occurrenceDatesJSON(_ dates: [CivilDate]) -> String {
        "[" + dates.map { "\"\($0.iso8601)\"" }.joined(separator: ",") + "]"
    }
}
