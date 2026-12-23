import Foundation

/// BL-09a archive payload, format version 1 (AC-036 and AC-037 depend on it). One DTO per
/// stored record type, mirroring every stored property so a restore is faithful. Dates are
/// seconds since the 2001 reference date as numbers so they round-trip exactly. Exchange-rate snapshots travel
/// inside `conversionEvidenceJSON` on the completed entries.
struct ArchiveCategory: Codable, Hashable, Sendable {
    var id: UUID
    var kindRawValue: String
    var canonicalKey: String?
    var name: String
    var createdAt: Date
    var updatedAt: Date

    init(_ record: CategoryRecord) {
        id = record.id
        kindRawValue = record.kindRawValue
        canonicalKey = record.canonicalKey
        name = record.name
        createdAt = record.createdAt
        updatedAt = record.updatedAt
    }
}

struct ArchiveFinancialCategory: Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var kindRawValue: String
    var expenseNatureRawValue: String?
    var canonicalKey: String?
    var isArchived: Bool
    var sortOrder: Int
    /// Added in format 10 (#262). Absent in an older archive, which restores to nil and draws the
    /// default token, symbol and no summary.
    var colorTokenRawValue: String? = nil
    var symbolName: String? = nil
    var summary: String? = nil
    var createdAt: Date
    var updatedAt: Date

    init(_ record: FinancialCategoryRecord) {
        id = record.id
        name = record.name
        kindRawValue = record.kindRawValue
        expenseNatureRawValue = record.expenseNatureRawValue
        canonicalKey = record.canonicalKey
        isArchived = record.isArchived
        sortOrder = record.sortOrder
        colorTokenRawValue = record.colorTokenRawValue
        symbolName = record.symbolName
        summary = record.summary
        createdAt = record.createdAt
        updatedAt = record.updatedAt
    }
}

/// #262 — a learned or stated category rule. The scope is stored as written: an account-scoped rule
/// keeps its account, and a user-wide one keeps none, so a restore cannot widen a rule's reach.
struct ArchiveCategoryRule: Codable, Hashable, Sendable {
    var id: UUID
    var scopeRawValue: String
    var accountID: UUID?
    var transactionKindRawValue: String
    var matchPattern: String
    var targetCategoryID: UUID
    var isEnabled: Bool
    var provenanceRawValue: String
    var evidenceJSON: String?
    var isSuppressed: Bool
    var createdAt: Date
    var updatedAt: Date

    init(_ record: CategoryRuleRecord) {
        id = record.id
        scopeRawValue = record.scopeRawValue
        accountID = record.accountID
        transactionKindRawValue = record.transactionKindRawValue
        matchPattern = record.matchPattern
        targetCategoryID = record.targetCategoryID
        isEnabled = record.isEnabled
        provenanceRawValue = record.provenanceRawValue
        evidenceJSON = record.evidenceJSON
        isSuppressed = record.isSuppressed
        createdAt = record.createdAt
        updatedAt = record.updatedAt
    }
}

/// #262 — a movement read but not yet written. It travels so a review can be resumed on another
/// device, and `committedTransactionID` says whether it has since become a real movement.
struct ArchiveCategoryCandidate: Codable, Hashable, Sendable {
    var id: UUID
    var transactionKindRawValue: String
    var amountCanonical: String
    var currencyCode: String
    var dateISO: String
    var descriptionText: String
    var accountID: UUID?
    var sourceContextJSON: String?
    var committedTransactionID: UUID?
    var createdAt: Date
    var updatedAt: Date

    init(_ record: CategoryCandidateRecord) {
        id = record.id
        transactionKindRawValue = record.transactionKindRawValue
        amountCanonical = record.amountCanonical
        currencyCode = record.currencyCode
        dateISO = record.dateISO
        descriptionText = record.descriptionText
        accountID = record.accountID
        sourceContextJSON = record.sourceContextJSON
        committedTransactionID = record.committedTransactionID
        createdAt = record.createdAt
        updatedAt = record.updatedAt
    }
}

/// #262 — a proposed category and the person's decision about it. `operationID` travels with it,
/// because a retry is matched on that identity and a restore that dropped it would let the same
/// decision be applied twice.
struct ArchiveCategorySuggestion: Codable, Hashable, Sendable {
    var id: UUID
    var candidateID: UUID
    var proposedCategoryID: UUID?
    var proposedNewCategoryName: String?
    var evidenceJSON: String?
    var confidenceBandRawValue: String
    var statusRawValue: String
    var operationID: UUID
    var committedTransactionID: UUID?
    var outcomeErrorText: String?
    var createdAt: Date
    var updatedAt: Date

    init(_ record: CategorySuggestionRecord) {
        id = record.id
        candidateID = record.candidateID
        proposedCategoryID = record.proposedCategoryID
        proposedNewCategoryName = record.proposedNewCategoryName
        evidenceJSON = record.evidenceJSON
        confidenceBandRawValue = record.confidenceBandRawValue
        statusRawValue = record.statusRawValue
        operationID = record.operationID
        committedTransactionID = record.committedTransactionID
        outcomeErrorText = record.outcomeErrorText
        createdAt = record.createdAt
        updatedAt = record.updatedAt
    }
}

struct ArchiveIncomeSource: Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var expectedAmountCanonical: String?
    var expectedCurrencyCode: String?
    var frequencyRawValue: String
    var nextExpectedDateISO: String?
    var isEnded: Bool
    var endedDateISO: String?
    var createdAt: Date
    var updatedAt: Date

    init(_ record: IncomeSourceRecord) {
        id = record.id
        name = record.name
        expectedAmountCanonical = record.expectedAmountCanonical
        expectedCurrencyCode = record.expectedCurrencyCode
        frequencyRawValue = record.frequencyRawValue
        nextExpectedDateISO = record.nextExpectedDateISO
        isEnded = record.isEnded
        endedDateISO = record.endedDateISO
        createdAt = record.createdAt
        updatedAt = record.updatedAt
    }
}

struct ArchiveExpectedIncomeEvent: Codable, Hashable, Sendable {
    var id: UUID
    var sourceID: UUID?
    var expectedDateISO: String
    var periodStartISO: String
    var periodEndISO: String
    var expectedAmountCanonical: String?
    var currencyCode: String?
    var note: String?
    var createdAt: Date
    var updatedAt: Date

    init(_ record: ExpectedIncomeEventRecord) {
        id = record.id
        sourceID = record.sourceID
        expectedDateISO = record.expectedDateISO
        periodStartISO = record.periodStartISO
        periodEndISO = record.periodEndISO
        expectedAmountCanonical = record.expectedAmountCanonical
        currencyCode = record.currencyCode
        note = record.note
        createdAt = record.createdAt
        updatedAt = record.updatedAt
    }
}

struct ArchiveTransaction: Codable, Hashable, Sendable {
    var id: UUID
    var kindRawValue: String
    var amountCanonical: String
    var currencyCode: String
    var dateISO: String
    var periodStartISO: String
    var periodEndISO: String
    var accountID: UUID?
    var categoryID: UUID?
    var linkedExpectedEventID: UUID?
    var linkedCommitmentID: UUID?
    var linkedSavingsGoalID: UUID?
    var linkedTransactionID: UUID?
    var conversionEvidenceJSON: String?
    /// Added in format 6 (FIN-19): which end of a transfer this record is. Absent on every other
    /// kind and in older archives.
    var transferDirectionRawValue: String?
    /// Added in format 5 (FIN-07). Absent in an older archive, which stays readable.
    var descriptionText: String?
    var note: String?
    var createdAt: Date
    var updatedAt: Date

    init(_ record: TransactionRecord) {
        id = record.id
        kindRawValue = record.kindRawValue
        amountCanonical = record.amountCanonical
        currencyCode = record.currencyCode
        dateISO = record.dateISO
        periodStartISO = record.periodStartISO
        periodEndISO = record.periodEndISO
        accountID = record.accountID
        categoryID = record.categoryID
        linkedExpectedEventID = record.linkedExpectedEventID
        linkedCommitmentID = record.linkedCommitmentID
        linkedSavingsGoalID = record.linkedSavingsGoalID
        linkedTransactionID = record.linkedTransactionID
        conversionEvidenceJSON = record.conversionEvidenceJSON
        transferDirectionRawValue = record.transferDirectionRawValue
        descriptionText = record.descriptionText.isEmpty ? nil : record.descriptionText
        note = record.note
        createdAt = record.createdAt
        updatedAt = record.updatedAt
    }
}

/// One FIN-19 financial account (format 6).
/// The audit a correction to a completed period writes (FIN-07 AC-5). It travels with the backup so
/// the reason and the before/after values survive a restore.
struct ArchiveTransactionAmendment: Codable, Hashable, Sendable {
    var id: UUID
    var transactionID: UUID
    var periodStartISO: String
    var periodEndISO: String
    var kindRawValue: String
    var reason: String
    var occurredAt: Date
    var beforeJSON: String?
    var afterJSON: String?
    var changedFieldsJSON: String?

    init(_ record: TransactionAmendmentRecord) {
        id = record.id
        transactionID = record.transactionID
        periodStartISO = record.periodStartISO
        periodEndISO = record.periodEndISO
        kindRawValue = record.kindRawValue
        reason = record.reason
        occurredAt = record.occurredAt
        beforeJSON = record.beforeJSON
        afterJSON = record.afterJSON
        changedFieldsJSON = record.changedFieldsJSON
    }
}

struct ArchiveFinancialAccount: Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var kindRawValue: String
    var currencyCode: String
    var openingBalanceCanonical: String?
    var openingBalanceDateISO: String?
    var isArchived: Bool
    var createdAt: Date
    var updatedAt: Date

    init(_ record: FinancialAccountRecord) {
        id = record.id
        name = record.name
        kindRawValue = record.kindRawValue
        currencyCode = record.currencyCode
        openingBalanceCanonical = record.openingBalanceCanonical
        openingBalanceDateISO = record.openingBalanceDateISO
        isArchived = record.isArchived
        createdAt = record.createdAt
        updatedAt = record.updatedAt
    }
}

struct ArchiveBudget: Codable, Hashable, Sendable {
    var id: UUID
    var periodStartISO: String
    var periodEndISO: String
    var statusRawValue: String
    var completedAt: Date?
    var completedSnapshotID: UUID?
    var createdAt: Date
    var updatedAt: Date

    init(_ record: BudgetRecord) {
        id = record.id
        periodStartISO = record.periodStartISO
        periodEndISO = record.periodEndISO
        statusRawValue = record.statusRawValue
        completedAt = record.completedAt
        completedSnapshotID = record.completedSnapshotID
        createdAt = record.createdAt
        updatedAt = record.updatedAt
    }
}

struct ArchiveBudgetAllocation: Codable, Hashable, Sendable {
    var id: UUID
    var budgetID: UUID
    var categoryID: UUID
    var amountCanonical: String
    var currencyCode: String
    var note: String?
    var createdAt: Date
    var updatedAt: Date

    init(_ record: BudgetAllocationRecord) {
        id = record.id
        budgetID = record.budgetID
        categoryID = record.categoryID
        amountCanonical = record.amountCanonical
        currencyCode = record.currencyCode
        note = record.note
        createdAt = record.createdAt
        updatedAt = record.updatedAt
    }
}

struct ArchiveCommitment: Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var categoryID: UUID
    var kindRawValue: String
    var dueDateISO: String?
    var activationDateISO: String?
    var recurrenceFrequencyRawValue: String?
    var recurrenceInterval: Int?
    var recurrenceAnchorISO: String?
    var recurrenceAnchorDay: Int?
    var recurrenceAnchorMonth: Int?
    var amountCanonical: String?
    var currencyCode: String?
    var note: String?
    var createdAt: Date
    var updatedAt: Date
    var effectiveEndDateISO: String?

    init(_ record: CommitmentRecord) {
        id = record.id
        name = record.name
        categoryID = record.categoryID
        kindRawValue = record.kindRawValue
        dueDateISO = record.dueDateISO
        activationDateISO = record.activationDateISO
        recurrenceFrequencyRawValue = record.recurrenceFrequencyRawValue
        recurrenceInterval = record.recurrenceInterval
        recurrenceAnchorISO = record.recurrenceAnchorISO
        recurrenceAnchorDay = record.recurrenceAnchorDay
        recurrenceAnchorMonth = record.recurrenceAnchorMonth
        amountCanonical = record.amountCanonical
        currencyCode = record.currencyCode
        note = record.note
        createdAt = record.createdAt
        updatedAt = record.updatedAt
        effectiveEndDateISO = record.effectiveEndDateISO
    }
}

struct ArchivePauseInterval: Codable, Hashable, Sendable {
    var id: UUID
    var commitmentID: UUID
    var startDateISO: String
    var endDateISO: String?
    var createdAt: Date

    init(_ record: CommitmentPauseIntervalRecord) {
        id = record.id
        commitmentID = record.commitmentID
        startDateISO = record.startDateISO
        endDateISO = record.endDateISO
        createdAt = record.createdAt
    }
}

struct ArchiveWorkingAccount: Codable, Hashable, Sendable {
    var id: UUID
    var calendarIdentity: String
    var periodLineageKey: String
    var versionKey: String
    var periodStartDateISO: String
    var periodEndDateISO: String
    var versionNumber: Int
    var statusRawValue: String
    var parentSnapshotID: UUID?
    var startedAt: Date
    var updatedAt: Date
    var completedSnapshotID: UUID?

    init(_ record: WorkingAccountRecord) {
        id = record.id
        calendarIdentity = record.calendarIdentity
        periodLineageKey = record.periodLineageKey
        versionKey = record.versionKey
        periodStartDateISO = record.periodStartDateISO
        periodEndDateISO = record.periodEndDateISO
        versionNumber = record.versionNumber
        statusRawValue = record.statusRawValue
        parentSnapshotID = record.parentSnapshotID
        startedAt = record.startedAt
        updatedAt = record.updatedAt
        completedSnapshotID = record.completedSnapshotID
    }
}

struct ArchiveWorkingEntry: Codable, Hashable, Sendable {
    var id: UUID
    var workingAccountID: UUID
    var commitmentID: UUID
    var entryKey: String
    var answerRawValue: String?
    var note: String?
    var lastSavedAt: Date?

    init(_ record: WorkingAccountEntryRecord) {
        id = record.id
        workingAccountID = record.workingAccountID
        commitmentID = record.commitmentID
        entryKey = record.entryKey
        answerRawValue = record.answerRawValue
        note = record.note
        lastSavedAt = record.lastSavedAt
    }
}

struct ArchiveCompletedSnapshot: Codable, Hashable, Sendable {
    var id: UUID
    var calendarIdentity: String
    var periodLineageKey: String
    var versionKey: String
    var periodStartDateISO: String
    var periodEndDateISO: String
    var versionNumber: Int
    var parentSnapshotID: UUID?
    var completedAt: Date
    var sourceWorkingAccountID: UUID
    var snapshotFormatVersion: Int
    var totalSummaryCanonicalJSON: String?
    /// #89: the totals this period was closed with, absent on a period completed before they were
    /// frozen and on any file written before format 11.
    var frozenTotalsCanonicalJSON: String? = nil

    init(_ record: CompletedAccountSnapshotRecord) {
        id = record.id
        calendarIdentity = record.calendarIdentity
        periodLineageKey = record.periodLineageKey
        versionKey = record.versionKey
        periodStartDateISO = record.periodStartDateISO
        periodEndDateISO = record.periodEndDateISO
        versionNumber = record.versionNumber
        parentSnapshotID = record.parentSnapshotID
        completedAt = record.completedAt
        sourceWorkingAccountID = record.sourceWorkingAccountID
        snapshotFormatVersion = record.snapshotFormatVersion
        totalSummaryCanonicalJSON = record.totalSummaryCanonicalJSON
        frozenTotalsCanonicalJSON = record.frozenTotalsCanonicalJSON
    }
}

struct ArchiveCompletedEntry: Codable, Hashable, Sendable {
    var id: UUID
    var snapshotID: UUID
    var originalCommitmentID: UUID
    var commitmentName: String
    var commitmentKindRawValue: String
    var categoryID: UUID
    var categoryLabel: String
    var dueDateISO: String?
    var recurrenceFrequencyRawValue: String?
    var recurrenceAnchorISO: String?
    var eligibleOccurrenceDatesJSON: String
    var amountCanonical: String?
    var currencyCode: String?
    var answerRawValue: String
    var note: String?
    var convertedAmountCanonical: String?
    var targetCurrencyCode: String?
    var conversionEvidenceJSON: String?
    var sourceWasEndedAtCompletion: Bool
    var snapshotFormatVersion: Int

    init(_ record: CompletedAccountEntrySnapshotRecord) {
        id = record.id
        snapshotID = record.snapshotID
        originalCommitmentID = record.originalCommitmentID
        commitmentName = record.commitmentName
        commitmentKindRawValue = record.commitmentKindRawValue
        categoryID = record.categoryID
        categoryLabel = record.categoryLabel
        dueDateISO = record.dueDateISO
        recurrenceFrequencyRawValue = record.recurrenceFrequencyRawValue
        recurrenceAnchorISO = record.recurrenceAnchorISO
        eligibleOccurrenceDatesJSON = record.eligibleOccurrenceDatesJSON
        amountCanonical = record.amountCanonical
        currencyCode = record.currencyCode
        answerRawValue = record.answerRawValue
        note = record.note
        convertedAmountCanonical = record.convertedAmountCanonical
        targetCurrencyCode = record.targetCurrencyCode
        conversionEvidenceJSON = record.conversionEvidenceJSON
        sourceWasEndedAtCompletion = record.sourceWasEndedAtCompletion
        snapshotFormatVersion = record.snapshotFormatVersion
    }
}

struct ArchiveAmendmentEvent: Codable, Hashable, Sendable {
    var id: UUID
    var periodLineageKey: String
    var fromSnapshotID: UUID?
    var toSnapshotID: UUID?
    var workingAccountID: UUID
    var occurredAt: Date
    var fieldChangesJSON: String

    init(_ record: AmendmentEventRecord) {
        id = record.id
        periodLineageKey = record.periodLineageKey
        fromSnapshotID = record.fromSnapshotID
        toSnapshotID = record.toSnapshotID
        workingAccountID = record.workingAccountID
        occurredAt = record.occurredAt
        fieldChangesJSON = record.fieldChangesJSON
    }
}

/// User preferences carried in an archive (Decision 31: settings and currency preferences).
/// App lock, first-launch state and test hooks are deliberately not included: they are
/// device state, and a restore must never switch a lock on or off on another device.
struct ArchiveSettings: Codable, Hashable, Sendable {
    var accountingDay: Int?
    var primaryCurrencyCode: String?
    var monthEndReminderEnabled: Bool?
    var monthEndReminderTime: String?
    var midMonthNudgeEnabled: Bool?
    var listGroupingEnabled: Bool?
    var listSortPreference: String?

    init(
        accountingDay: Int? = nil,
        primaryCurrencyCode: String? = nil,
        monthEndReminderEnabled: Bool? = nil,
        monthEndReminderTime: String? = nil,
        midMonthNudgeEnabled: Bool? = nil,
        listGroupingEnabled: Bool? = nil,
        listSortPreference: String? = nil
    ) {
        self.accountingDay = accountingDay
        self.primaryCurrencyCode = primaryCurrencyCode
        self.monthEndReminderEnabled = monthEndReminderEnabled
        self.monthEndReminderTime = monthEndReminderTime
        self.midMonthNudgeEnabled = midMonthNudgeEnabled
        self.listGroupingEnabled = listGroupingEnabled
        self.listSortPreference = listSortPreference
    }

    /// Reads only values that are actually stored; an unset preference stays nil.
    static func capture(from defaults: UserDefaults) -> ArchiveSettings {
        func int(_ key: String) -> Int? { defaults.object(forKey: key) == nil ? nil : defaults.integer(forKey: key) }
        func bool(_ key: String) -> Bool? { defaults.object(forKey: key) == nil ? nil : defaults.bool(forKey: key) }
        return ArchiveSettings(
            accountingDay: int(FirstLaunchSetup.accountingDayKey),
            primaryCurrencyCode: defaults.string(forKey: FirstLaunchSetup.primaryCurrencyCodeKey),
            monthEndReminderEnabled: bool(ReminderPreferences.monthEndEnabledKey),
            monthEndReminderTime: defaults.string(forKey: ReminderPreferences.monthEndTimeKey),
            midMonthNudgeEnabled: bool(ReminderPreferences.midMonthNudgeEnabledKey),
            listGroupingEnabled: bool("listGroupingEnabled"),
            listSortPreference: defaults.string(forKey: "listSortPreference")
        )
    }
}

/// Everything in an archive. `counts` lets a restore preview show sizes without walking
/// each list.
struct ArchivePayload: Codable, Hashable, Sendable {
    var createdAt: Date
    var appVersion: String?
    var schemaVersion: String
    var settings: ArchiveSettings
    var categories: [ArchiveCategory]
    var commitments: [ArchiveCommitment]
    var pauseIntervals: [ArchivePauseInterval]
    var workingAccounts: [ArchiveWorkingAccount]
    var workingEntries: [ArchiveWorkingEntry]
    var completedSnapshots: [ArchiveCompletedSnapshot]
    var completedEntries: [ArchiveCompletedEntry]
    var amendmentEvents: [ArchiveAmendmentEvent]
    /// Added in format 2 (FIN-04). Absent in a format 1 archive, which is still readable.
    var financialCategories: [ArchiveFinancialCategory]? = nil
    /// Added in format 3 (FIN-03). Absent in an older archive, which stays readable.
    var incomeSources: [ArchiveIncomeSource]? = nil
    var expectedIncomeEvents: [ArchiveExpectedIncomeEvent]? = nil
    var transactions: [ArchiveTransaction]? = nil
    /// Added in format 4 (FIN-05). Absent in an older archive, which stays readable.
    var budgets: [ArchiveBudget]? = nil
    var budgetAllocations: [ArchiveBudgetAllocation]? = nil
    /// Added in format 6 (FIN-19). Absent in an older archive, which stays readable.
    var financialAccounts: [ArchiveFinancialAccount]? = nil
    /// Added in format 6 (FIN-07's amendment path). Absent in an older archive, which stays readable.
    var transactionAmendments: [ArchiveTransactionAmendment]? = nil
    /// Added in format 7 (FIN-11). Absent in an older archive, which stays readable.
    var savingsGoals: [ArchiveSavingsGoal]? = nil
    /// Added in format 8 (FIN-12). Absent in an older archive, which stays readable.
    var rolloverEvents: [ArchiveRolloverEvent]? = nil
    /// Added in format 9 (FIN-12). Absent in an older archive, which stays readable and leaves every
    /// category on the default reset.
    var rolloverRules: [ArchiveRolloverRule]? = nil
    /// Added in format 10 (#262). Absent in an older archive, which stays readable and restores with
    /// no learned rules, no suggestions and no pending candidates.
    var categoryRules: [ArchiveCategoryRule]? = nil
    var categoryCandidates: [ArchiveCategoryCandidate]? = nil
    var categorySuggestions: [ArchiveCategorySuggestion]? = nil
    /// Added in format 7 (FIN-10's review records). Absent in an older archive, which stays readable.
    var reviewExplanations: [ArchiveReviewExplanation]? = nil
    var completedReviews: [ArchiveCompletedReview]? = nil

    var counts: ArchiveCounts {
        ArchiveCounts(
            categories: categories.count,
            commitments: commitments.count,
            pauseIntervals: pauseIntervals.count,
            workingAccounts: workingAccounts.count,
            workingEntries: workingEntries.count,
            completedSnapshots: completedSnapshots.count,
            completedEntries: completedEntries.count,
            amendmentEvents: amendmentEvents.count,
            financialCategories: (financialCategories ?? []).count,
            incomeSources: (incomeSources ?? []).count,
            expectedIncomeEvents: (expectedIncomeEvents ?? []).count,
            transactions: (transactions ?? []).count,
            budgets: (budgets ?? []).count,
            budgetAllocations: (budgetAllocations ?? []).count,
            financialAccounts: (financialAccounts ?? []).count,
            transactionAmendments: (transactionAmendments ?? []).count,
            savingsGoals: (savingsGoals ?? []).count,
            rolloverEvents: (rolloverEvents ?? []).count,
            rolloverRules: (rolloverRules ?? []).count,
            reviewExplanations: (reviewExplanations ?? []).count,
            completedReviews: (completedReviews ?? []).count,
            categoryRules: (categoryRules ?? []).count,
            categoryCandidates: (categoryCandidates ?? []).count,
            categorySuggestions: (categorySuggestions ?? []).count
        )
    }
}

struct ArchiveCounts: Hashable, Sendable {
    var categories: Int
    var commitments: Int
    var pauseIntervals: Int
    var workingAccounts: Int
    var workingEntries: Int
    var completedSnapshots: Int
    var completedEntries: Int
    var amendmentEvents: Int
    var financialCategories: Int = 0
    var incomeSources: Int = 0
    var expectedIncomeEvents: Int = 0
    var transactions: Int = 0
    var budgets: Int = 0
    var budgetAllocations: Int = 0
    var financialAccounts: Int = 0
    var transactionAmendments: Int = 0
    var savingsGoals: Int = 0
    var rolloverEvents: Int = 0
    var rolloverRules: Int = 0
    var reviewExplanations: Int = 0
    var completedReviews: Int = 0
    /// #262, format 10. Defaulted so a caller that predates them still builds.
    var categoryRules: Int = 0
    var categoryCandidates: Int = 0
    var categorySuggestions: Int = 0
}


// MARK: - FIN-11 savings goals and FIN-10's review records

/// A carried balance, carried so a restore does not leave a rollover the user can see out of a
/// backup they took (FIN-12).
struct ArchiveRolloverEvent: Codable, Hashable, Sendable {
    var id: UUID
    var categoryID: UUID
    var fromPeriodStartISO: String
    var toPeriodStartISO: String
    var amountCanonical: String
    var currencyCode: String
    var createdAt: Date

    init(_ record: RolloverEventRecord) {
        id = record.id
        categoryID = record.categoryID
        fromPeriodStartISO = record.fromPeriodStartISO
        toPeriodStartISO = record.toPeriodStartISO
        amountCanonical = record.amountCanonical
        currencyCode = record.currencyCode
        createdAt = record.createdAt
    }
}

/// A category's rollover choice, carried so a restore does not turn a category the user set to carry
/// back into one that resets (FIN-12). The rule decides every later period boundary, so losing it
/// changes the future, not just the record of the past.
struct ArchiveRolloverRule: Codable, Hashable, Sendable {
    var id: UUID
    var categoryID: UUID
    var ruleRawValue: String
    var updatedAt: Date

    init(_ record: RolloverRuleRecord) {
        id = record.id
        categoryID = record.categoryID
        ruleRawValue = record.ruleRawValue
        updatedAt = record.updatedAt
    }
}

/// A savings goal, carried so a restore does not leave contributions pointing at a goal that is not
/// there (FIN-11).
struct ArchiveSavingsGoal: Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var targetAmountCanonical: String?
    var currencyCode: String?
    var targetDateISO: String?
    var isArchived: Bool
    var createdAt: Date
    var updatedAt: Date

    init(_ record: SavingsGoalRecord) {
        id = record.id
        name = record.name
        targetAmountCanonical = record.targetAmountCanonical
        currencyCode = record.currencyCode
        targetDateISO = record.targetDateISO
        isArchived = record.isArchived
        createdAt = record.createdAt
        updatedAt = record.updatedAt
    }
}

/// What the user wrote about a period's line while it was open (FIN-10).
struct ArchiveReviewExplanation: Codable, Hashable, Sendable {
    var id: UUID
    var periodLineageKey: String
    var periodStartISO: String
    var periodEndISO: String
    var lineKey: String
    var explanationText: String
    var createdAt: Date
    var updatedAt: Date

    init(_ record: ReviewExplanationRecord) {
        id = record.id
        periodLineageKey = record.periodLineageKey
        periodStartISO = record.periodStartISO
        periodEndISO = record.periodEndISO
        lineKey = record.lineKey
        explanationText = record.explanationText
        createdAt = record.createdAt
        updatedAt = record.updatedAt
    }
}

/// The review frozen into a completed period (FIN-10).
struct ArchiveCompletedReview: Codable, Hashable, Sendable {
    var id: UUID
    var snapshotID: UUID
    var periodLineageKey: String
    var periodStartISO: String
    var periodEndISO: String
    var completedAt: Date
    var reviewFormatVersion: Int
    var payloadJSON: String

    init(_ record: CompletedReviewRecord) {
        id = record.id
        snapshotID = record.snapshotID
        periodLineageKey = record.periodLineageKey
        periodStartISO = record.periodStartISO
        periodEndISO = record.periodEndISO
        completedAt = record.completedAt
        reviewFormatVersion = record.reviewFormatVersion
        payloadJSON = record.payloadJSON
    }
}
