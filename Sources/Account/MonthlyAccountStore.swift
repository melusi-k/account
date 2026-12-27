import Foundation
import SwiftData

enum MonthlyAccountStoreError: Error, Equatable {
    case workingAccountNotFound
    case originalCommitmentNotFound
    case missingDueDate
}

/// One period's presentation state for the Account tab.
struct MonthlyAccountPeriodOverview: Equatable, Sendable {
    let period: AccountingPeriod
    let label: String
    let availability: MonthlyAccountAvailability
    let workingAccountID: UUID?
    let answeredCount: Int
    let entryCount: Int
    /// The latest completed version for this period's lineage, when one exists, so the
    /// Account tab can open the completed account directly (Stage 2 Account journey).
    let latestCompletedSnapshotID: UUID?
}

/// SwiftData-facing monthly-account operations. All writes go through
/// AccountPersistenceOperations transactions, so a save is durable before the app
/// confirms it (AC-022, AC-047) and eligibility reconciliation keeps answers on
/// still-eligible entries (AC-021a).
@MainActor
enum MonthlyAccountStore {

    /// Live schedules for every commitment with a usable stored shape, including ended
    /// commitments, which keep their pre-end eligible occurrences (Decision 11, AC-021a).
    static func schedulesByCommitment(in context: ModelContext) throws -> [UUID: CommitmentSchedule] {
        let commitments = try context.fetch(FetchDescriptor<CommitmentRecord>())
        // #197: one fetch for the whole pause table, not one fetch per commitment. The per-commitment
        // read made this linear in the number of commitments in the store, and the walkthrough reads
        // schedules every time it reads the walkthrough: on the main thread, in the same turn as an
        // answer, which is the turn a person is typing into the note field. A store with a few
        // hundred commitments paid for the shape of this read in dropped keystrokes.
        let pausesByCommitment = Dictionary(
            grouping: try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>()),
            by: \.commitmentID
        )
        var result: [UUID: CommitmentSchedule] = [:]
        for commitment in commitments {
            let pauses = (pausesByCommitment[commitment.id] ?? []).compactMap { record -> PauseIntervalValue? in
                guard let start = try? CivilDate(iso8601: record.startDateISO) else { return nil }
                let end = record.endDateISO.flatMap { try? CivilDate(iso8601: $0) }
                return try? PauseIntervalValue(id: record.id, startDate: start, endDate: end)
            }
            if let schedule = CommitmentManagement.scheduleValue(for: commitment, pauses: pauses) {
                result[commitment.id] = schedule
            }
        }
        return result
    }

    static func eligibleSet(in period: AccountingPeriod, in context: ModelContext) throws -> [UUID: [CivilDate]] {
        try MonthlyAccountEngine.eligibleOccurrences(
            schedulesByCommitment: schedulesByCommitment(in: context),
            in: period
        )
    }

    static func overview(
        for period: AccountingPeriod,
        in context: ModelContext
    ) throws -> MonthlyAccountPeriodOverview {
        let eligible = try eligibleSet(in: period, in: context)
        let lineageKey = WorkingAccountRecord.makePeriodLineageKey(
            calendarIdentity: "primary",
            startDateISO: period.startDate.iso8601,
            endDateISO: period.endDate.iso8601
        )
        let accounts = try context.fetch(FetchDescriptor<WorkingAccountRecord>(
            predicate: #Predicate { $0.periodLineageKey == lineageKey }
        ))
        let inProgress = accounts.first { $0.statusRawValue == "inProgress" }
        let snapshots = try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>(
            predicate: #Predicate { $0.periodLineageKey == lineageKey }
        ))

        var answeredCount = 0
        var entryCount = 0
        if let inProgress {
            let accountID = inProgress.id
            let entries = try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>(
                predicate: #Predicate { $0.workingAccountID == accountID }
            ))
            entryCount = entries.count
            answeredCount = entries.count(where: { $0.answerRawValue != nil })
        }

        let availability: MonthlyAccountAvailability
        if eligible.isEmpty {
            // Nothing eligible: no account, no session, no reminder (Decisions 88-89).
            availability = .empty
        } else if inProgress != nil {
            availability = .inProgress
        } else if !snapshots.isEmpty {
            availability = .completed
        } else {
            availability = .available
        }

        let latestCompleted = snapshots.max { $0.versionNumber < $1.versionNumber }
        return MonthlyAccountPeriodOverview(
            period: period,
            label: MonthlyAccountEngine.periodLabel(period),
            availability: availability,
            workingAccountID: inProgress?.id,
            answeredCount: answeredCount,
            entryCount: entryCount,
            latestCompletedSnapshotID: latestCompleted?.id
        )
    }

    static func currentPeriodOverview(
        accountingDay: Int,
        in context: ModelContext,
        today: CivilDate = CivilDate.today()
    ) throws -> MonthlyAccountPeriodOverview {
        let period = try AccountingCalendarEngine.period(containing: today, accountingDay: accountingDay)
        return try overview(for: period, in: context)
    }

    /// The Live Activity's content for one working-account session, read from the store.
    ///
    /// ActivityKit renders a copy of the content state and cannot read the store itself, so that
    /// copy has to be built from the same figures the rest of the app shows. The Settings card reads
    /// `currentPeriodOverview`, and this returns content derived from that same overview, so the two
    /// cannot disagree. Built from anywhere else — the walkthrough's own loaded entries, say — the
    /// copy goes stale the moment a commitment or an answer changes outside that one screen.
    static func liveActivityContent(
        workingAccountID: UUID,
        in context: ModelContext
    ) throws -> LiveActivityContent? {
        let id = workingAccountID
        guard let account = try context.fetch(FetchDescriptor<WorkingAccountRecord>(
            predicate: #Predicate { $0.id == id }
        )).first else { return nil }
        guard let start = try? CivilDate(iso8601: account.periodStartDateISO),
              let end = try? CivilDate(iso8601: account.periodEndDateISO),
              let period = try? AccountingPeriod(startDate: start, endDate: end)
        else { return nil }
        let overview = try overview(for: period, in: context)
        return LiveActivityContent(
            periodLabel: overview.label,
            // The status comes from the account that is open, not from whether the lineage has a
            // completed snapshot: an amendment is exactly the case where both are true at once, and
            // deriving it from `latestCompletedSnapshotID` pushed "Completed" to the Lock Screen
            // while the user was still answering the amendment.
            status: overview.availability == .completed ? .completed : .inProgress,
            answered: overview.answeredCount,
            total: overview.entryCount
        )
    }

    /// Begins or resumes the account for a period. Returns nil for an empty period and
    /// never creates a session for one (AC-020, Decision 88). Late eligibility makes
    /// accounting available here without any retroactive reminder (Decision 89).
    @discardableResult
    static func begin(
        period: AccountingPeriod,
        in context: ModelContext,
        now: Date = .now
    ) throws -> WorkingAccountRecord? {
        let eligible = try eligibleSet(in: period, in: context)
        return try AccountPersistenceOperations.startOrResumeWorkingAccount(
            periodStartDate: period.startDate,
            periodEndDate: period.endDate,
            eligibleCommitmentIDs: eligible.keys.sorted { $0.uuidString < $1.uuidString },
            in: context,
            startedAt: now
        )
    }

    /// Entries in walkthrough order (Decision 86, Decision 104 tie-break). A first-run
    /// account resolves displayed commitment details from the live source records. An
    /// amendment (an account with a parent snapshot) shows the parent snapshot's frozen
    /// details for every entry it recorded, so a later source-commitment edit can never
    /// rewrite what the historical account shows; only entries added to the amendment
    /// after reopening resolve live (BL-05 contract section 5).
    /// Applies the shared category grouping only when the UI supplies its preference.
    /// Non-UI history operations default to a stable globally sorted order.
    static func walkthroughEntries(
        for accountID: UUID,
        sort: CommitmentSortPreference,
        groupingEnabled: Bool = false,
        in context: ModelContext
    ) throws -> [WalkthroughEntry] {
        let id = accountID
        let accounts = try context.fetch(FetchDescriptor<WorkingAccountRecord>(
            predicate: #Predicate { $0.id == id }
        ))
        guard let account = accounts.first,
              let start = try? CivilDate(iso8601: account.periodStartDateISO),
              let end = try? CivilDate(iso8601: account.periodEndDateISO),
              let period = try? AccountingPeriod(startDate: start, endDate: end) else {
            throw MonthlyAccountStoreError.workingAccountNotFound
        }

        let entries = try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>(
            predicate: #Predicate { $0.workingAccountID == id }
        ))
        let commitments = try context.fetch(FetchDescriptor<CommitmentRecord>())
        let categories = try context.fetch(FetchDescriptor<CategoryRecord>())
        let commitmentsByID = Dictionary(uniqueKeysWithValues: commitments.map { ($0.id, $0) })
        let categoryNames = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name) })
        let schedules = try schedulesByCommitment(in: context)

        // Amendment entries come from the parent snapshot's frozen rows, so the
        // historical account is insulated from later source-commitment edits, endings
        // and deletions (BL-05 contract section 5).
        var frozenByCommitment: [UUID: CompletedAccountEntrySnapshotRecord] = [:]
        if let parentID = account.parentSnapshotID {
            let frozenRows = try context.fetch(FetchDescriptor<CompletedAccountEntrySnapshotRecord>(
                predicate: #Predicate { $0.snapshotID == parentID }
            ))
            frozenByCommitment = Dictionary(uniqueKeysWithValues: frozenRows.map {
                ($0.originalCommitmentID, $0)
            })
        }
        let isAmendment = account.parentSnapshotID != nil

        var mapped: [WalkthroughEntry] = []
        for entry in entries {
            let liveCommitment = commitmentsByID[entry.commitmentID]
            if isAmendment, let frozen = frozenByCommitment[entry.commitmentID] {
                // Every displayed detail is frozen, including the ended state recorded
                // at completion: ending or deleting the source commitment afterwards
                // changes nothing here. Only createdAt, which the snapshot does not
                // record, still resolves live.
                mapped.append(WalkthroughEntry(
                    id: entry.id,
                    commitmentID: entry.commitmentID,
                    name: frozen.commitmentName,
                    categoryID: frozen.categoryID,
                    categoryName: frozen.categoryLabel,
                    kind: CommitmentKind(rawValue: frozen.commitmentKindRawValue) ?? .onceOff,
                    createdAt: liveCommitment?.createdAt ?? account.startedAt,
                    dueDate: frozen.dueDateISO.flatMap { try? CivilDate(iso8601: $0) },
                    eligibleOccurrenceDates: frozenOccurrenceDates(frozen.eligibleOccurrenceDatesJSON),
                    amountCanonical: frozen.amountCanonical,
                    currencyCode: frozen.currencyCode,
                    isEnded: frozen.sourceWasEndedAtCompletion,
                    answer: entry.answerRawValue.flatMap { AccountAnswer(rawValue: $0) },
                    note: entry.note,
                    lastSavedAt: entry.lastSavedAt
                ))
                continue
            }
            guard let commitment = liveCommitment else {
                continue
            }
            let occurrenceDates = schedules[entry.commitmentID]
                .map { (try? CommitmentEligibilityEngine.eligibleOccurrenceDates(for: $0, in: period)) ?? [] }
                ?? []
            mapped.append(WalkthroughEntry(
                id: entry.id,
                commitmentID: entry.commitmentID,
                name: commitment.name,
                categoryID: commitment.categoryID,
                categoryName: categoryNames[commitment.categoryID] ?? "Deleted category",
                kind: CommitmentKind(rawValue: commitment.kindRawValue) ?? .onceOff,
                createdAt: commitment.createdAt,
                dueDate: commitment.dueDateISO.flatMap { try? CivilDate(iso8601: $0) },
                eligibleOccurrenceDates: occurrenceDates,
                amountCanonical: commitment.amountCanonical,
                currencyCode: commitment.currencyCode,
                isEnded: commitment.isEnded,
                answer: entry.answerRawValue.flatMap { AccountAnswer(rawValue: $0) },
                note: entry.note,
                lastSavedAt: entry.lastSavedAt
            ))
        }
        let sorted = MonthlyAccountEngine.orderedEntries(mapped, sort: sort)
        guard groupingEnabled else { return sorted }

        // Reuse the commitments list's canonical category ordering. Sorting is applied
        // before grouping, so each category retains the selected sort preference.
        let listItems = sorted.map { entry in
            CommitmentListItem(
                id: entry.id,
                name: entry.name,
                categoryID: entry.categoryID,
                categoryName: entry.categoryName,
                kind: entry.kind,
                isEnded: entry.isEnded,
                createdAt: entry.createdAt,
                dueDate: entry.dueDate,
                activationDate: nil,
                frequency: nil,
                amountCanonical: entry.amountCanonical,
                currencyCode: entry.currencyCode
            )
        }
        let groupedIDs = CommitmentListQueryEngine.grouped(listItems, categories: categories)
            .flatMap(\.items)
            .map(\.id)
        let entriesByID = Dictionary(uniqueKeysWithValues: sorted.map { ($0.id, $0) })
        return groupedIDs.compactMap { entriesByID[$0] }
    }

    /// Persists an answer and its optional note immediately; the caller reports the save
    /// as complete only after this returns (AC-022, Decision 87). A blank note is stored
    /// as absent, never as empty text. No answer is ever inferred or defaulted.
    static func recordAnswer(
        entryID: UUID,
        answer: AccountAnswer,
        note: String?,
        in context: ModelContext,
        now: Date = .now
    ) throws {
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        try AccountPersistenceOperations.saveAnswer(
            entryID: entryID,
            answer: answer,
            note: (trimmed?.isEmpty ?? true) ? nil : trimmed,
            in: context,
            savedAt: now
        )
    }

    /// Missed and current periods that have eligible commitments but no completed account,
    /// newest first. Each missed period stays completable later; nothing is fabricated or
    /// silently skipped (Decision 16, AC-024).
    static func unansweredPeriodOverviews(
        accountingDay: Int,
        in context: ModelContext,
        today: CivilDate = CivilDate.today(),
        limit: Int = 24
    ) throws -> [MonthlyAccountPeriodOverview] {
        let schedules = try schedulesByCommitment(in: context)
        let periods = try MonthlyAccountEngine.accountablePeriods(
            schedulesByCommitment: schedules,
            accountingDay: accountingDay,
            through: today,
            limit: limit
        )
        var overviews: [MonthlyAccountPeriodOverview] = []
        for period in periods {
            let overview = try self.overview(for: period, in: context)
            if overview.availability != .completed && overview.availability != .empty {
                overviews.append(overview)
            }
        }
        return overviews
    }

    /// Closes a once-off after the monthly account (Decision 6, AC-023): it ends on its
    /// due date, which keeps the answered period's eligibility intact while removing the
    /// commitment from the active list.
    static func closeOnceOff(
        commitmentID: UUID,
        in context: ModelContext,
        now: Date = .now
    ) throws {
        let dueDate = try requireDueDate(commitmentID: commitmentID, in: context)
        try CommitmentManagement.endCommitment(
            id: commitmentID,
            effectiveEndDate: dueDate,
            in: context,
            now: now
        )
    }

    /// Carries a partly-kept once-off forward (Decision 6, AC-023). The replacement is
    /// created only from the user-confirmed draft; no remainder is calculated or assumed
    /// from the original amount. Replacement creation and the original's closure are ONE
    /// transaction: both commit or neither persists, and a failure surfaces to the
    /// caller instead of silently leaving a partial carry. allowDuplicate because the
    /// carried name often matches the still-active original and the user explicitly
    /// confirmed the carry.
    @discardableResult
    static func carryForwardOnceOff(
        replacement: ValidatedCommitment,
        endingOriginalID: UUID,
        accountingDay: Int,
        in context: ModelContext,
        now: Date = .now
    ) throws -> CommitmentRecord {
        try CommitmentManagement.carryForwardCommitment(
            replacement,
            allowDuplicate: true,
            endingOriginalID: endingOriginalID,
            accountingDay: accountingDay,
            in: context,
            now: now
        )
    }

    /// Decodes a snapshot row's frozen eligible-occurrence list; unreadable data yields
    /// no dates rather than a failed load.
    private static func frozenOccurrenceDates(_ json: String) -> [CivilDate] {
        guard let data = json.data(using: .utf8),
              let isoDates = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return isoDates.compactMap { try? CivilDate(iso8601: $0) }
    }

    private static func requireDueDate(commitmentID: UUID, in context: ModelContext) throws -> CivilDate {
        let id = commitmentID
        let commitments = try context.fetch(FetchDescriptor<CommitmentRecord>(
            predicate: #Predicate { $0.id == id }
        ))
        guard let commitment = commitments.first else {
            throw MonthlyAccountStoreError.originalCommitmentNotFound
        }
        guard let iso = commitment.dueDateISO, let dueDate = try? CivilDate(iso8601: iso) else {
            throw MonthlyAccountStoreError.missingDueDate
        }
        return dueDate
    }
}
