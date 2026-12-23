import Foundation
import SwiftData

@Model
final class CategoryRecord {
    @Attribute(.unique) var id: UUID
    var kindRawValue: String
    var canonicalKey: String?
    var name: String
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        kindRawValue: String,
        canonicalKey: String? = nil,
        name: String,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.kindRawValue = kindRawValue
        self.canonicalKey = canonicalKey
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

@Model
final class CommitmentRecord {
    @Attribute(.unique) var id: UUID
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

    init(
        id: UUID = UUID(),
        name: String,
        categoryID: UUID,
        kindRawValue: String,
        dueDateISO: String? = nil,
        activationDateISO: String? = nil,
        recurrenceFrequencyRawValue: String? = nil,
        recurrenceInterval: Int? = nil,
        recurrenceAnchorISO: String? = nil,
        recurrenceAnchorDay: Int? = nil,
        recurrenceAnchorMonth: Int? = nil,
        amountCanonical: String? = nil,
        currencyCode: String? = nil,
        note: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now,
        effectiveEndDateISO: String? = nil
    ) {
        self.id = id
        self.name = name
        self.categoryID = categoryID
        self.kindRawValue = kindRawValue
        self.dueDateISO = dueDateISO
        self.activationDateISO = activationDateISO
        self.recurrenceFrequencyRawValue = recurrenceFrequencyRawValue
        self.recurrenceInterval = recurrenceInterval
        self.recurrenceAnchorISO = recurrenceAnchorISO
        self.recurrenceAnchorDay = recurrenceAnchorDay
        self.recurrenceAnchorMonth = recurrenceAnchorMonth
        self.amountCanonical = amountCanonical
        self.currencyCode = currencyCode
        self.note = note
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.effectiveEndDateISO = effectiveEndDateISO
    }

    var isEnded: Bool { effectiveEndDateISO != nil }
}

@Model
final class CommitmentPauseIntervalRecord {
    @Attribute(.unique) var id: UUID
    var commitmentID: UUID
    var startDateISO: String
    /// Exclusive end date; nil means the pause is currently open.
    var endDateISO: String?
    var createdAt: Date

    init(
        id: UUID = UUID(),
        commitmentID: UUID,
        startDateISO: String,
        endDateISO: String? = nil,
        createdAt: Date = .now
    ) {
        self.id = id
        self.commitmentID = commitmentID
        self.startDateISO = startDateISO
        self.endDateISO = endDateISO
        self.createdAt = createdAt
    }
}

@Model
final class WorkingAccountRecord {
    @Attribute(.unique) var id: UUID
    var calendarIdentity: String
    var periodLineageKey: String
    @Attribute(.unique) var versionKey: String
    var periodStartDateISO: String
    var periodEndDateISO: String
    var versionNumber: Int
    var statusRawValue: String
    var parentSnapshotID: UUID?
    var startedAt: Date
    var updatedAt: Date
    var completedSnapshotID: UUID?

    init(
        id: UUID = UUID(),
        calendarIdentity: String = "primary",
        periodStartDateISO: String,
        periodEndDateISO: String,
        versionNumber: Int = 1,
        statusRawValue: String = "inProgress",
        parentSnapshotID: UUID? = nil,
        startedAt: Date = .now,
        updatedAt: Date = .now,
        completedSnapshotID: UUID? = nil
    ) {
        self.id = id
        self.calendarIdentity = calendarIdentity
        self.periodStartDateISO = periodStartDateISO
        self.periodEndDateISO = periodEndDateISO
        let lineageKey = Self.makePeriodLineageKey(
            calendarIdentity: calendarIdentity,
            startDateISO: periodStartDateISO,
            endDateISO: periodEndDateISO
        )
        self.periodLineageKey = lineageKey
        self.versionNumber = versionNumber
        self.versionKey = "\(lineageKey)|v\(versionNumber)"
        self.statusRawValue = statusRawValue
        self.parentSnapshotID = parentSnapshotID
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.completedSnapshotID = completedSnapshotID
    }

    static func makePeriodLineageKey(
        calendarIdentity: String,
        startDateISO: String,
        endDateISO: String
    ) -> String {
        "\(calendarIdentity)|\(startDateISO)|\(endDateISO)"
    }
}

@Model
final class WorkingAccountEntryRecord {
    @Attribute(.unique) var id: UUID
    var workingAccountID: UUID
    var commitmentID: UUID
    @Attribute(.unique) var entryKey: String
    var answerRawValue: String?
    var note: String?
    var lastSavedAt: Date?

    init(
        id: UUID = UUID(),
        workingAccountID: UUID,
        commitmentID: UUID,
        answerRawValue: String? = nil,
        note: String? = nil,
        lastSavedAt: Date? = nil
    ) {
        self.id = id
        self.workingAccountID = workingAccountID
        self.commitmentID = commitmentID
        self.entryKey = "\(workingAccountID.uuidString)|\(commitmentID.uuidString)"
        self.answerRawValue = answerRawValue
        self.note = note
        self.lastSavedAt = lastSavedAt
    }
}

@Model
final class CompletedAccountSnapshotRecord {
    @Attribute(.unique) var id: UUID
    var calendarIdentity: String
    var periodLineageKey: String
    @Attribute(.unique) var versionKey: String
    var periodStartDateISO: String
    var periodEndDateISO: String
    var versionNumber: Int
    var parentSnapshotID: UUID?
    var completedAt: Date
    var sourceWorkingAccountID: UUID
    var snapshotFormatVersion: Int
    var totalSummaryCanonicalJSON: String?
    /// #89 (slice 2): the income, expense and allocation totals this period was closed with, frozen
    /// onto the period so a later month's numbers cannot change what an earlier one said. One
    /// canonical, versioned payload rather than a column per figure, because the contract forbids
    /// cross-currency arithmetic: a period can hold rows in more than one currency, and each row
    /// carries its own code. Nil on a period completed before V14 recorded them, which reads as
    /// "not recorded" rather than as zero.
    var frozenTotalsCanonicalJSON: String? = nil

    init(
        id: UUID = UUID(),
        calendarIdentity: String = "primary",
        periodStartDateISO: String,
        periodEndDateISO: String,
        versionNumber: Int,
        parentSnapshotID: UUID? = nil,
        completedAt: Date = .now,
        sourceWorkingAccountID: UUID,
        snapshotFormatVersion: Int = 1,
        totalSummaryCanonicalJSON: String? = nil,
        frozenTotalsCanonicalJSON: String? = nil
    ) {
        self.id = id
        self.calendarIdentity = calendarIdentity
        self.periodStartDateISO = periodStartDateISO
        self.periodEndDateISO = periodEndDateISO
        let lineageKey = WorkingAccountRecord.makePeriodLineageKey(
            calendarIdentity: calendarIdentity,
            startDateISO: periodStartDateISO,
            endDateISO: periodEndDateISO
        )
        self.periodLineageKey = lineageKey
        self.versionNumber = versionNumber
        self.versionKey = "\(lineageKey)|v\(versionNumber)"
        self.parentSnapshotID = parentSnapshotID
        self.completedAt = completedAt
        self.sourceWorkingAccountID = sourceWorkingAccountID
        self.snapshotFormatVersion = snapshotFormatVersion
        self.totalSummaryCanonicalJSON = totalSummaryCanonicalJSON
        self.frozenTotalsCanonicalJSON = frozenTotalsCanonicalJSON
    }
}

@Model
final class CompletedAccountEntrySnapshotRecord {
    @Attribute(.unique) var id: UUID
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
    /// Whether the source commitment was ended at the moment this version completed.
    /// The amendment view shows this frozen value, so ending a commitment AFTER
    /// completion can never change what a historical entry displays.
    var sourceWasEndedAtCompletion: Bool
    var snapshotFormatVersion: Int

    init(
        id: UUID = UUID(),
        snapshotID: UUID,
        originalCommitmentID: UUID,
        commitmentName: String,
        commitmentKindRawValue: String,
        categoryID: UUID,
        categoryLabel: String,
        dueDateISO: String? = nil,
        recurrenceFrequencyRawValue: String? = nil,
        recurrenceAnchorISO: String? = nil,
        eligibleOccurrenceDatesJSON: String = "[]",
        amountCanonical: String? = nil,
        currencyCode: String? = nil,
        answerRawValue: String,
        note: String? = nil,
        convertedAmountCanonical: String? = nil,
        targetCurrencyCode: String? = nil,
        conversionEvidenceJSON: String? = nil,
        sourceWasEndedAtCompletion: Bool = false,
        snapshotFormatVersion: Int = 1
    ) {
        self.id = id
        self.snapshotID = snapshotID
        self.originalCommitmentID = originalCommitmentID
        self.commitmentName = commitmentName
        self.commitmentKindRawValue = commitmentKindRawValue
        self.categoryID = categoryID
        self.categoryLabel = categoryLabel
        self.dueDateISO = dueDateISO
        self.recurrenceFrequencyRawValue = recurrenceFrequencyRawValue
        self.recurrenceAnchorISO = recurrenceAnchorISO
        self.eligibleOccurrenceDatesJSON = eligibleOccurrenceDatesJSON
        self.amountCanonical = amountCanonical
        self.currencyCode = currencyCode
        self.answerRawValue = answerRawValue
        self.note = note
        self.convertedAmountCanonical = convertedAmountCanonical
        self.targetCurrencyCode = targetCurrencyCode
        self.conversionEvidenceJSON = conversionEvidenceJSON
        self.sourceWasEndedAtCompletion = sourceWasEndedAtCompletion
        self.snapshotFormatVersion = snapshotFormatVersion
    }
}

@Model
final class AmendmentEventRecord {
    @Attribute(.unique) var id: UUID
    var periodLineageKey: String
    var fromSnapshotID: UUID?
    var toSnapshotID: UUID?
    var workingAccountID: UUID
    var occurredAt: Date
    /// Versioned JSON containing typed/canonical before and after values.
    var fieldChangesJSON: String

    init(
        id: UUID = UUID(),
        periodLineageKey: String,
        fromSnapshotID: UUID? = nil,
        toSnapshotID: UUID? = nil,
        workingAccountID: UUID,
        occurredAt: Date = .now,
        fieldChangesJSON: String
    ) {
        self.id = id
        self.periodLineageKey = periodLineageKey
        self.fromSnapshotID = fromSnapshotID
        self.toSnapshotID = toSnapshotID
        self.workingAccountID = workingAccountID
        self.occurredAt = occurredAt
        self.fieldChangesJSON = fieldChangesJSON
    }
}

/// Version 1, the first record set. Every entry is a frozen copy, never a live class: a version that
/// lists a live class changes its schema hash the moment that class changes, and a store written by
/// the build that shipped the version then matches nothing in the plan. The copies live in version 6,
/// which froze every entity as it stood when it stopped being current. See
/// `docs/SCHEMA-VERSION-POLICY.md`.
enum AccountSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            AccountSchemaV6.CategoryRecord.self,
            AccountSchemaV6.CommitmentRecord.self,
            AccountSchemaV6.CommitmentPauseIntervalRecord.self,
            AccountSchemaV6.WorkingAccountRecord.self,
            AccountSchemaV6.WorkingAccountEntryRecord.self,
            AccountSchemaV6.CompletedAccountSnapshotRecord.self,
            AccountSchemaV6.CompletedAccountEntrySnapshotRecord.self,
            AccountSchemaV6.AmendmentEventRecord.self
        ]
    }
}

/// Version 2 adds the FIN-04 financial category record (FIN-02 section 5.3). The change is
/// additive: no V1 record gains, loses or changes a property, so the migration is lightweight and
/// existing stores open in place.
enum AccountSchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            AccountSchemaV6.CategoryRecord.self,
            AccountSchemaV6.CommitmentRecord.self,
            AccountSchemaV6.CommitmentPauseIntervalRecord.self,
            AccountSchemaV6.WorkingAccountRecord.self,
            AccountSchemaV6.WorkingAccountEntryRecord.self,
            AccountSchemaV6.CompletedAccountSnapshotRecord.self,
            AccountSchemaV6.CompletedAccountEntrySnapshotRecord.self,
            AccountSchemaV6.AmendmentEventRecord.self,
            AccountSchemaV6.FinancialCategoryRecord.self
        ]
    }
}

/// Version 3 adds the FIN-03 income records: income sources, their expected events, and the
/// transaction record that carries a receipt (FIN-02 sections 5.1, 5.2 and 5.7). Additive again.
///
/// Every entity here is a frozen copy. The transaction record is frozen in this version because its
/// shape changed twice after it shipped, and v0.2.594 is the build whose store proves it; the other
/// eleven come from version 6's copies, which are the same shapes this version has always computed
/// from the live classes. A version's schema hash is computed from the entities it lists, so a
/// version that lists a live class silently changes its hash every time that class gains a field: a
/// store written by the build that shipped the version then matches nothing in the plan and cannot
/// open.
enum AccountSchemaV3: VersionedSchema {
    static let versionIdentifier = Schema.Version(3, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            TransactionRecord.self,
            AccountSchemaV6.CategoryRecord.self,
            AccountSchemaV6.CommitmentRecord.self,
            AccountSchemaV6.CommitmentPauseIntervalRecord.self,
            AccountSchemaV6.WorkingAccountRecord.self,
            AccountSchemaV6.WorkingAccountEntryRecord.self,
            AccountSchemaV6.CompletedAccountSnapshotRecord.self,
            AccountSchemaV6.CompletedAccountEntrySnapshotRecord.self,
            AccountSchemaV6.AmendmentEventRecord.self,
            AccountSchemaV6.FinancialCategoryRecord.self,
            AccountSchemaV6.IncomeSourceRecord.self,
            AccountSchemaV6.ExpectedIncomeEventRecord.self
        ]
    }

    /// `TransactionRecord` as v0.2.594 shipped it: seventeen stored properties, no
    /// `descriptionText` (FIN-07 added it for version 5) and no `transferDirectionRawValue`
    /// (FIN-19 added it for version 6). The copy is nested inside this version so it keeps the
    /// simple type name `TransactionRecord`: SwiftData derives an entity's name from the model
    /// type's simple name, and a top-level rename would present a different entity name and hash.
    /// Do not add fields here. A new field belongs to a new version.
    @Model
    final class TransactionRecord {
        @Attribute(.unique) var id: UUID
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
        var note: String?
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            kindRawValue: String,
            amountCanonical: String,
            currencyCode: String,
            dateISO: String,
            periodStartISO: String,
            periodEndISO: String,
            accountID: UUID? = nil,
            categoryID: UUID? = nil,
            linkedExpectedEventID: UUID? = nil,
            linkedCommitmentID: UUID? = nil,
            linkedSavingsGoalID: UUID? = nil,
            linkedTransactionID: UUID? = nil,
            conversionEvidenceJSON: String? = nil,
            note: String? = nil,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.kindRawValue = kindRawValue
            self.amountCanonical = amountCanonical
            self.currencyCode = currencyCode
            self.dateISO = dateISO
            self.periodStartISO = periodStartISO
            self.periodEndISO = periodEndISO
            self.accountID = accountID
            self.categoryID = categoryID
            self.linkedExpectedEventID = linkedExpectedEventID
            self.linkedCommitmentID = linkedCommitmentID
            self.linkedSavingsGoalID = linkedSavingsGoalID
            self.linkedTransactionID = linkedTransactionID
            self.conversionEvidenceJSON = conversionEvidenceJSON
            self.note = note
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        var kind: TransactionKind? { TransactionKind(rawValue: kindRawValue) }

        var amount: DecimalAmount? { try? DecimalAmount(value: amountCanonical, currencyCode: currencyCode) }

        var date: CivilDate? { try? CivilDate(iso8601: dateISO) }
    }
}

/// Version 4 adds the FIN-05 budget records: the period's budget and its category allocations
/// (FIN-02 sections 5.4 and 5.5). Additive again, and it keeps version 3's frozen transaction
/// record: FIN-05 changed no existing record.
enum AccountSchemaV4: VersionedSchema {
    static let versionIdentifier = Schema.Version(4, 0, 0)

    static var models: [any PersistentModel.Type] {
        AccountSchemaV3.models + [AccountSchemaV6.BudgetRecord.self, AccountSchemaV6.BudgetAllocationRecord.self]
    }
}

/// Version 5 adds one record type: the FIN-07 amendment record, the audit a correction to a
/// completed period writes. Additive, so the stage is lightweight. FIN-07's description field rides
/// this stage: a version is added when the record set changes, never for a field alone, because two
/// versions with the same record set share one schema checksum and SwiftData refuses a plan whose
/// stages share a checksum.
enum AccountSchemaV5: VersionedSchema {
    static let versionIdentifier = Schema.Version(5, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            TransactionRecord.self,
            AccountSchemaV6.CategoryRecord.self,
            AccountSchemaV6.CommitmentRecord.self,
            AccountSchemaV6.CommitmentPauseIntervalRecord.self,
            AccountSchemaV6.WorkingAccountRecord.self,
            AccountSchemaV6.WorkingAccountEntryRecord.self,
            AccountSchemaV6.CompletedAccountSnapshotRecord.self,
            AccountSchemaV6.CompletedAccountEntrySnapshotRecord.self,
            AccountSchemaV6.AmendmentEventRecord.self,
            AccountSchemaV6.FinancialCategoryRecord.self,
            AccountSchemaV6.IncomeSourceRecord.self,
            AccountSchemaV6.ExpectedIncomeEventRecord.self,
            AccountSchemaV6.BudgetRecord.self,
            AccountSchemaV6.BudgetAllocationRecord.self,
            AccountSchemaV6.TransactionAmendmentRecord.self
        ]
    }

    /// `TransactionRecord` as version 5 shipped it: version 3's shape plus the FIN-07 description,
    /// and still without FIN-19's transfer direction. Frozen for the same reason as version 3's.
    @Model
    final class TransactionRecord {
        @Attribute(.unique) var id: UUID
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
        var descriptionText: String = ""
        var note: String?
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            kindRawValue: String,
            amountCanonical: String,
            currencyCode: String,
            dateISO: String,
            periodStartISO: String,
            periodEndISO: String,
            accountID: UUID? = nil,
            categoryID: UUID? = nil,
            linkedExpectedEventID: UUID? = nil,
            linkedCommitmentID: UUID? = nil,
            linkedSavingsGoalID: UUID? = nil,
            linkedTransactionID: UUID? = nil,
            conversionEvidenceJSON: String? = nil,
            descriptionText: String = "",
            note: String? = nil,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.kindRawValue = kindRawValue
            self.amountCanonical = amountCanonical
            self.currencyCode = currencyCode
            self.dateISO = dateISO
            self.periodStartISO = periodStartISO
            self.periodEndISO = periodEndISO
            self.accountID = accountID
            self.categoryID = categoryID
            self.linkedExpectedEventID = linkedExpectedEventID
            self.linkedCommitmentID = linkedCommitmentID
            self.linkedSavingsGoalID = linkedSavingsGoalID
            self.linkedTransactionID = linkedTransactionID
            self.conversionEvidenceJSON = conversionEvidenceJSON
            self.descriptionText = descriptionText
            self.note = note
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        var kind: TransactionKind? { TransactionKind(rawValue: kindRawValue) }

        var amount: DecimalAmount? { try? DecimalAmount(value: amountCanonical, currencyCode: currencyCode) }

        var date: CivilDate? { try? CivilDate(iso8601: dateISO) }
    }
}

/// Version 6 adds the FIN-19 financial account record: the cash and bank accounts the user defines,
/// which is what lets a transfer be a linked pair instead of a single one-sided movement.
///
/// Version 6 is **frozen**: every entity below is a copy taken from the code the v0.2.708 build
/// shipped, not the live class. This is the rule that last night was missing. A version's schema hash
/// is computed from the entities it lists, so a version that lists a live class silently changes its
/// hash the next time that class gains a field, and a store written by the build that shipped it then
/// matches nothing in the plan and cannot open. Version 6 stopped being current the moment version 7
/// existed, so it is pinned here and stays pinned. Do not add fields to these copies, and do not
/// point them back at the live classes: a change belongs to the current version and to a new stage.
enum AccountSchemaV6: VersionedSchema {
    static let versionIdentifier = Schema.Version(6, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            CategoryRecord.self,
            CommitmentRecord.self,
            CommitmentPauseIntervalRecord.self,
            WorkingAccountRecord.self,
            WorkingAccountEntryRecord.self,
            CompletedAccountSnapshotRecord.self,
            CompletedAccountEntrySnapshotRecord.self,
            AmendmentEventRecord.self,
            FinancialCategoryRecord.self,
            IncomeSourceRecord.self,
            ExpectedIncomeEventRecord.self,
            TransactionRecord.self,
            BudgetRecord.self,
            BudgetAllocationRecord.self,
            TransactionAmendmentRecord.self,
            FinancialAccountRecord.self
        ]
    }

        // MARK: CategoryRecord (from Sources/Account/AccountModels.swift)
    @Model
    final class CategoryRecord {
        @Attribute(.unique) var id: UUID
        var kindRawValue: String
        var canonicalKey: String?
        var name: String
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            kindRawValue: String,
            canonicalKey: String? = nil,
            name: String,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.kindRawValue = kindRawValue
            self.canonicalKey = canonicalKey
            self.name = name
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }

        // MARK: CommitmentRecord (from Sources/Account/AccountModels.swift)
    @Model
    final class CommitmentRecord {
        @Attribute(.unique) var id: UUID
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

        init(
            id: UUID = UUID(),
            name: String,
            categoryID: UUID,
            kindRawValue: String,
            dueDateISO: String? = nil,
            activationDateISO: String? = nil,
            recurrenceFrequencyRawValue: String? = nil,
            recurrenceInterval: Int? = nil,
            recurrenceAnchorISO: String? = nil,
            recurrenceAnchorDay: Int? = nil,
            recurrenceAnchorMonth: Int? = nil,
            amountCanonical: String? = nil,
            currencyCode: String? = nil,
            note: String? = nil,
            createdAt: Date = .now,
            updatedAt: Date = .now,
            effectiveEndDateISO: String? = nil
        ) {
            self.id = id
            self.name = name
            self.categoryID = categoryID
            self.kindRawValue = kindRawValue
            self.dueDateISO = dueDateISO
            self.activationDateISO = activationDateISO
            self.recurrenceFrequencyRawValue = recurrenceFrequencyRawValue
            self.recurrenceInterval = recurrenceInterval
            self.recurrenceAnchorISO = recurrenceAnchorISO
            self.recurrenceAnchorDay = recurrenceAnchorDay
            self.recurrenceAnchorMonth = recurrenceAnchorMonth
            self.amountCanonical = amountCanonical
            self.currencyCode = currencyCode
            self.note = note
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.effectiveEndDateISO = effectiveEndDateISO
        }

        var isEnded: Bool { effectiveEndDateISO != nil }
    }

        // MARK: CommitmentPauseIntervalRecord (from Sources/Account/AccountModels.swift)
    @Model
    final class CommitmentPauseIntervalRecord {
        @Attribute(.unique) var id: UUID
        var commitmentID: UUID
        var startDateISO: String
        /// Exclusive end date; nil means the pause is currently open.
        var endDateISO: String?
        var createdAt: Date

        init(
            id: UUID = UUID(),
            commitmentID: UUID,
            startDateISO: String,
            endDateISO: String? = nil,
            createdAt: Date = .now
        ) {
            self.id = id
            self.commitmentID = commitmentID
            self.startDateISO = startDateISO
            self.endDateISO = endDateISO
            self.createdAt = createdAt
        }
    }

        // MARK: WorkingAccountRecord (from Sources/Account/AccountModels.swift)
    @Model
    final class WorkingAccountRecord {
        @Attribute(.unique) var id: UUID
        var calendarIdentity: String
        var periodLineageKey: String
        @Attribute(.unique) var versionKey: String
        var periodStartDateISO: String
        var periodEndDateISO: String
        var versionNumber: Int
        var statusRawValue: String
        var parentSnapshotID: UUID?
        var startedAt: Date
        var updatedAt: Date
        var completedSnapshotID: UUID?

        init(
            id: UUID = UUID(),
            calendarIdentity: String = "primary",
            periodStartDateISO: String,
            periodEndDateISO: String,
            versionNumber: Int = 1,
            statusRawValue: String = "inProgress",
            parentSnapshotID: UUID? = nil,
            startedAt: Date = .now,
            updatedAt: Date = .now,
            completedSnapshotID: UUID? = nil
        ) {
            self.id = id
            self.calendarIdentity = calendarIdentity
            self.periodStartDateISO = periodStartDateISO
            self.periodEndDateISO = periodEndDateISO
            let lineageKey = Self.makePeriodLineageKey(
                calendarIdentity: calendarIdentity,
                startDateISO: periodStartDateISO,
                endDateISO: periodEndDateISO
            )
            self.periodLineageKey = lineageKey
            self.versionNumber = versionNumber
            self.versionKey = "\(lineageKey)|v\(versionNumber)"
            self.statusRawValue = statusRawValue
            self.parentSnapshotID = parentSnapshotID
            self.startedAt = startedAt
            self.updatedAt = updatedAt
            self.completedSnapshotID = completedSnapshotID
        }

        static func makePeriodLineageKey(
            calendarIdentity: String,
            startDateISO: String,
            endDateISO: String
        ) -> String {
            "\(calendarIdentity)|\(startDateISO)|\(endDateISO)"
        }
    }

        // MARK: WorkingAccountEntryRecord (from Sources/Account/AccountModels.swift)
    @Model
    final class WorkingAccountEntryRecord {
        @Attribute(.unique) var id: UUID
        var workingAccountID: UUID
        var commitmentID: UUID
        @Attribute(.unique) var entryKey: String
        var answerRawValue: String?
        var note: String?
        var lastSavedAt: Date?

        init(
            id: UUID = UUID(),
            workingAccountID: UUID,
            commitmentID: UUID,
            answerRawValue: String? = nil,
            note: String? = nil,
            lastSavedAt: Date? = nil
        ) {
            self.id = id
            self.workingAccountID = workingAccountID
            self.commitmentID = commitmentID
            self.entryKey = "\(workingAccountID.uuidString)|\(commitmentID.uuidString)"
            self.answerRawValue = answerRawValue
            self.note = note
            self.lastSavedAt = lastSavedAt
        }
    }

        // MARK: CompletedAccountSnapshotRecord (from Sources/Account/AccountModels.swift)
    @Model
    final class CompletedAccountSnapshotRecord {
        @Attribute(.unique) var id: UUID
        var calendarIdentity: String
        var periodLineageKey: String
        @Attribute(.unique) var versionKey: String
        var periodStartDateISO: String
        var periodEndDateISO: String
        var versionNumber: Int
        var parentSnapshotID: UUID?
        var completedAt: Date
        var sourceWorkingAccountID: UUID
        var snapshotFormatVersion: Int
        var totalSummaryCanonicalJSON: String?

        init(
            id: UUID = UUID(),
            calendarIdentity: String = "primary",
            periodStartDateISO: String,
            periodEndDateISO: String,
            versionNumber: Int,
            parentSnapshotID: UUID? = nil,
            completedAt: Date = .now,
            sourceWorkingAccountID: UUID,
            snapshotFormatVersion: Int = 1,
            totalSummaryCanonicalJSON: String? = nil
        ) {
            self.id = id
            self.calendarIdentity = calendarIdentity
            self.periodStartDateISO = periodStartDateISO
            self.periodEndDateISO = periodEndDateISO
            let lineageKey = WorkingAccountRecord.makePeriodLineageKey(
                calendarIdentity: calendarIdentity,
                startDateISO: periodStartDateISO,
                endDateISO: periodEndDateISO
            )
            self.periodLineageKey = lineageKey
            self.versionNumber = versionNumber
            self.versionKey = "\(lineageKey)|v\(versionNumber)"
            self.parentSnapshotID = parentSnapshotID
            self.completedAt = completedAt
            self.sourceWorkingAccountID = sourceWorkingAccountID
            self.snapshotFormatVersion = snapshotFormatVersion
            self.totalSummaryCanonicalJSON = totalSummaryCanonicalJSON
        }
    }

        // MARK: CompletedAccountEntrySnapshotRecord (from Sources/Account/AccountModels.swift)
    @Model
    final class CompletedAccountEntrySnapshotRecord {
        @Attribute(.unique) var id: UUID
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
        /// Whether the source commitment was ended at the moment this version completed.
        /// The amendment view shows this frozen value, so ending a commitment AFTER
        /// completion can never change what a historical entry displays.
        var sourceWasEndedAtCompletion: Bool
        var snapshotFormatVersion: Int

        init(
            id: UUID = UUID(),
            snapshotID: UUID,
            originalCommitmentID: UUID,
            commitmentName: String,
            commitmentKindRawValue: String,
            categoryID: UUID,
            categoryLabel: String,
            dueDateISO: String? = nil,
            recurrenceFrequencyRawValue: String? = nil,
            recurrenceAnchorISO: String? = nil,
            eligibleOccurrenceDatesJSON: String = "[]",
            amountCanonical: String? = nil,
            currencyCode: String? = nil,
            answerRawValue: String,
            note: String? = nil,
            convertedAmountCanonical: String? = nil,
            targetCurrencyCode: String? = nil,
            conversionEvidenceJSON: String? = nil,
            sourceWasEndedAtCompletion: Bool = false,
            snapshotFormatVersion: Int = 1
        ) {
            self.id = id
            self.snapshotID = snapshotID
            self.originalCommitmentID = originalCommitmentID
            self.commitmentName = commitmentName
            self.commitmentKindRawValue = commitmentKindRawValue
            self.categoryID = categoryID
            self.categoryLabel = categoryLabel
            self.dueDateISO = dueDateISO
            self.recurrenceFrequencyRawValue = recurrenceFrequencyRawValue
            self.recurrenceAnchorISO = recurrenceAnchorISO
            self.eligibleOccurrenceDatesJSON = eligibleOccurrenceDatesJSON
            self.amountCanonical = amountCanonical
            self.currencyCode = currencyCode
            self.answerRawValue = answerRawValue
            self.note = note
            self.convertedAmountCanonical = convertedAmountCanonical
            self.targetCurrencyCode = targetCurrencyCode
            self.conversionEvidenceJSON = conversionEvidenceJSON
            self.sourceWasEndedAtCompletion = sourceWasEndedAtCompletion
            self.snapshotFormatVersion = snapshotFormatVersion
        }
    }

        // MARK: AmendmentEventRecord (from Sources/Account/AccountModels.swift)
    @Model
    final class AmendmentEventRecord {
        @Attribute(.unique) var id: UUID
        var periodLineageKey: String
        var fromSnapshotID: UUID?
        var toSnapshotID: UUID?
        var workingAccountID: UUID
        var occurredAt: Date
        /// Versioned JSON containing typed/canonical before and after values.
        var fieldChangesJSON: String

        init(
            id: UUID = UUID(),
            periodLineageKey: String,
            fromSnapshotID: UUID? = nil,
            toSnapshotID: UUID? = nil,
            workingAccountID: UUID,
            occurredAt: Date = .now,
            fieldChangesJSON: String
        ) {
            self.id = id
            self.periodLineageKey = periodLineageKey
            self.fromSnapshotID = fromSnapshotID
            self.toSnapshotID = toSnapshotID
            self.workingAccountID = workingAccountID
            self.occurredAt = occurredAt
            self.fieldChangesJSON = fieldChangesJSON
        }
    }

        // MARK: FinancialCategoryRecord (from Sources/Account/FinancialCategoryModels.swift)
    @Model
    final class FinancialCategoryRecord {
        @Attribute(.unique) var id: UUID
        var name: String
        var kindRawValue: String
        var expenseNatureRawValue: String?
        var canonicalKey: String?
        var isArchived: Bool
        var sortOrder: Int
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            name: String,
            kindRawValue: String,
            expenseNatureRawValue: String? = nil,
            canonicalKey: String? = nil,
            isArchived: Bool = false,
            sortOrder: Int,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.name = name
            self.kindRawValue = kindRawValue
            self.expenseNatureRawValue = expenseNatureRawValue
            self.canonicalKey = canonicalKey
            self.isArchived = isArchived
            self.sortOrder = sortOrder
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        var kind: FinancialCategoryKind? {
            FinancialCategoryKind(rawValue: kindRawValue)
        }

        var expenseNature: FinancialCategoryExpenseNature? {
            expenseNatureRawValue.flatMap(FinancialCategoryExpenseNature.init(rawValue:))
        }

        var isDefault: Bool { canonicalKey != nil }
    }

        // MARK: IncomeSourceRecord (from Sources/Account/IncomeModels.swift)
    @Model
    final class IncomeSourceRecord {
        @Attribute(.unique) var id: UUID
        var name: String
        var expectedAmountCanonical: String?
        var expectedCurrencyCode: String?
        var frequencyRawValue: String
        var nextExpectedDateISO: String?
        var isEnded: Bool
        var endedDateISO: String?
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            name: String,
            expectedAmountCanonical: String? = nil,
            expectedCurrencyCode: String? = nil,
            frequencyRawValue: String,
            nextExpectedDateISO: String? = nil,
            isEnded: Bool = false,
            endedDateISO: String? = nil,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.name = name
            self.expectedAmountCanonical = expectedAmountCanonical
            self.expectedCurrencyCode = expectedCurrencyCode
            self.frequencyRawValue = frequencyRawValue
            self.nextExpectedDateISO = nextExpectedDateISO
            self.isEnded = isEnded
            self.endedDateISO = endedDateISO
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        var frequency: IncomeFrequency? { IncomeFrequency(rawValue: frequencyRawValue) }

        var expectedAmount: DecimalAmount? {
            guard let expectedAmountCanonical, let expectedCurrencyCode else { return nil }
            return try? DecimalAmount(value: expectedAmountCanonical, currencyCode: expectedCurrencyCode)
        }

        /// A source with no next expected date is paused: alive, with history, producing nothing new.
        var isPaused: Bool { !isEnded && nextExpectedDateISO == nil }
    }

        // MARK: ExpectedIncomeEventRecord (from Sources/Account/IncomeModels.swift)
    @Model
    final class ExpectedIncomeEventRecord {
        @Attribute(.unique) var id: UUID
        var sourceID: UUID?
        var expectedDateISO: String
        var periodStartISO: String
        var periodEndISO: String
        var expectedAmountCanonical: String?
        var currencyCode: String?
        var note: String?
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            sourceID: UUID? = nil,
            expectedDateISO: String,
            periodStartISO: String,
            periodEndISO: String,
            expectedAmountCanonical: String? = nil,
            currencyCode: String? = nil,
            note: String? = nil,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.sourceID = sourceID
            self.expectedDateISO = expectedDateISO
            self.periodStartISO = periodStartISO
            self.periodEndISO = periodEndISO
            self.expectedAmountCanonical = expectedAmountCanonical
            self.currencyCode = currencyCode
            self.note = note
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        var expectedDate: CivilDate? { try? CivilDate(iso8601: expectedDateISO) }

        var expectedAmount: DecimalAmount? {
            guard let expectedAmountCanonical, let currencyCode else { return nil }
            return try? DecimalAmount(value: expectedAmountCanonical, currencyCode: currencyCode)
        }
    }

        // MARK: TransactionRecord (from Sources/Account/IncomeModels.swift)
    @Model
    final class TransactionRecord {
        @Attribute(.unique) var id: UUID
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
        /// FIN-07: what the movement was, in the user's own words. A defaulted field, so the store
        /// migrates to schema V5 without a custom stage and an income receipt written by FIN-03 reads
        /// back unchanged.
        var descriptionText: String = ""
        /// FIN-19: which end of a transfer this record is, `debit` or `credit`. Nil for every other
        /// kind. A transfer pair is symmetric in shape, so this is what makes an account's balance a
        /// signed sum (FIN-02 sections 5.7 and 7). Defaulted, so it rides the V6 stage.
        var transferDirectionRawValue: String?
        var note: String?
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            kindRawValue: String,
            amountCanonical: String,
            currencyCode: String,
            dateISO: String,
            periodStartISO: String,
            periodEndISO: String,
            accountID: UUID? = nil,
            categoryID: UUID? = nil,
            linkedExpectedEventID: UUID? = nil,
            linkedCommitmentID: UUID? = nil,
            linkedSavingsGoalID: UUID? = nil,
            linkedTransactionID: UUID? = nil,
            conversionEvidenceJSON: String? = nil,
            transferDirectionRawValue: String? = nil,
            descriptionText: String = "",
            note: String? = nil,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.kindRawValue = kindRawValue
            self.amountCanonical = amountCanonical
            self.currencyCode = currencyCode
            self.dateISO = dateISO
            self.periodStartISO = periodStartISO
            self.periodEndISO = periodEndISO
            self.accountID = accountID
            self.categoryID = categoryID
            self.linkedExpectedEventID = linkedExpectedEventID
            self.linkedCommitmentID = linkedCommitmentID
            self.linkedSavingsGoalID = linkedSavingsGoalID
            self.linkedTransactionID = linkedTransactionID
            self.conversionEvidenceJSON = conversionEvidenceJSON
            self.transferDirectionRawValue = transferDirectionRawValue
            self.descriptionText = descriptionText
            self.note = note
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        var kind: TransactionKind? { TransactionKind(rawValue: kindRawValue) }

        var amount: DecimalAmount? { try? DecimalAmount(value: amountCanonical, currencyCode: currencyCode) }

        var date: CivilDate? { try? CivilDate(iso8601: dateISO) }

        /// Which end of a transfer this record is, when it is one.
        var transferDirection: TransferDirection? {
            guard let raw = transferDirectionRawValue else { return nil }
            return TransferDirection(rawValue: raw)
        }

        /// The period the movement belongs to, as stored on the record (PRD-002 rule 4.1).
        var period: AccountingPeriod? {
            guard let start = try? CivilDate(iso8601: periodStartISO),
                  let end = try? CivilDate(iso8601: periodEndISO) else { return nil }
            return try? AccountingPeriod(startDate: start, endDate: end)
        }
    }

        // MARK: BudgetRecord (from Sources/Account/BudgetModels.swift)
    @Model
    final class BudgetRecord {
        @Attribute(.unique) var id: UUID
        var periodStartISO: String
        var periodEndISO: String
        var statusRawValue: String
        var completedAt: Date?
        var completedSnapshotID: UUID?
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            periodStartISO: String,
            periodEndISO: String,
            statusRawValue: String = BudgetStatus.open.rawValue,
            completedAt: Date? = nil,
            completedSnapshotID: UUID? = nil,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.periodStartISO = periodStartISO
            self.periodEndISO = periodEndISO
            self.statusRawValue = statusRawValue
            self.completedAt = completedAt
            self.completedSnapshotID = completedSnapshotID
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        var status: BudgetStatus? { BudgetStatus(rawValue: statusRawValue) }

        var isCompleted: Bool { statusRawValue == BudgetStatus.completed.rawValue }

        var periodStart: CivilDate? { try? CivilDate(iso8601: periodStartISO) }

        var periodEnd: CivilDate? { try? CivilDate(iso8601: periodEndISO) }

        var period: AccountingPeriod? {
            guard let periodStart, let periodEnd else { return nil }
            return try? AccountingPeriod(startDate: periodStart, endDate: periodEnd)
        }
    }

        // MARK: BudgetAllocationRecord (from Sources/Account/BudgetModels.swift)
    @Model
    final class BudgetAllocationRecord {
        @Attribute(.unique) var id: UUID
        var budgetID: UUID
        var categoryID: UUID
        var amountCanonical: String
        var currencyCode: String
        var note: String?
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            budgetID: UUID,
            categoryID: UUID,
            amountCanonical: String,
            currencyCode: String,
            note: String? = nil,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.budgetID = budgetID
            self.categoryID = categoryID
            self.amountCanonical = amountCanonical
            self.currencyCode = currencyCode
            self.note = note
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        var amount: DecimalAmount? {
            try? DecimalAmount(value: amountCanonical, currencyCode: currencyCode)
        }
    }

        // MARK: TransactionAmendmentRecord (from Sources/Account/TransactionAmendments.swift)
    @Model
    final class TransactionAmendmentRecord {
        @Attribute(.unique) var id: UUID
        /// The movement corrected. For a removed movement this is the id it had.
        var transactionID: UUID
        /// The period the correction belongs to: the period the movement was in when it was corrected.
        var periodStartISO: String
        var periodEndISO: String
        var kindRawValue: String
        /// Why the user corrected a closed period. Required, so an audit row always says why.
        var reason: String
        var occurredAt: Date
        /// The movement as it stood, canonical JSON. Absent when the amendment added it.
        var beforeJSON: String?
        /// The movement as it stands, canonical JSON. Absent when the amendment removed it.
        var afterJSON: String?
        /// The field names that changed, sorted. Absent when nothing existed on one side.
        var changedFieldsJSON: String?

        init(
            id: UUID = UUID(),
            transactionID: UUID,
            periodStartISO: String,
            periodEndISO: String,
            kindRawValue: String,
            reason: String,
            occurredAt: Date = .now,
            beforeJSON: String? = nil,
            afterJSON: String? = nil,
            changedFieldsJSON: String? = nil
        ) {
            self.id = id
            self.transactionID = transactionID
            self.periodStartISO = periodStartISO
            self.periodEndISO = periodEndISO
            self.kindRawValue = kindRawValue
            self.reason = reason
            self.occurredAt = occurredAt
            self.beforeJSON = beforeJSON
            self.afterJSON = afterJSON
            self.changedFieldsJSON = changedFieldsJSON
        }

        var kind: TransactionAmendmentKind? { TransactionAmendmentKind(rawValue: kindRawValue) }

        var changedFields: [String] {
            guard let json = changedFieldsJSON, let data = json.data(using: .utf8) else { return [] }
            return (try? JSONDecoder().decode([String].self, from: data)) ?? []
        }

        var period: AccountingPeriod? {
            guard let start = try? CivilDate(iso8601: periodStartISO),
                  let end = try? CivilDate(iso8601: periodEndISO) else { return nil }
            return try? AccountingPeriod(startDate: start, endDate: end)
        }
    }

        // MARK: FinancialAccountRecord (from Sources/Account/FinancialAccountModels.swift)
    @Model
    final class FinancialAccountRecord {
        @Attribute(.unique) var id: UUID
        var name: String
        var kindRawValue: String
        var currencyCode: String
        /// Absent means no opening balance was recorded: shown as unavailable, never as zero.
        var openingBalanceCanonical: String?
        var openingBalanceDateISO: String?
        var isArchived: Bool
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            name: String,
            kindRawValue: String,
            currencyCode: String,
            openingBalanceCanonical: String? = nil,
            openingBalanceDateISO: String? = nil,
            isArchived: Bool = false,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.name = name
            self.kindRawValue = kindRawValue
            self.currencyCode = currencyCode
            self.openingBalanceCanonical = openingBalanceCanonical
            self.openingBalanceDateISO = openingBalanceDateISO
            self.isArchived = isArchived
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        var kind: FinancialAccountKind? { FinancialAccountKind(rawValue: kindRawValue) }

        var openingBalance: DecimalAmount? {
            guard let canonical = openingBalanceCanonical else { return nil }
            return try? DecimalAmount(value: canonical, currencyCode: currencyCode)
        }

        var openingBalanceDate: CivilDate? {
            guard let iso = openingBalanceDateISO else { return nil }
            return try? CivilDate(iso8601: iso)
        }
    }
}


/// Version 7 adds the FIN-10 review records: the explanations the user writes about a period's lines
/// while it is open, and the review frozen into a completed period.
///
/// Version 7 is **frozen**: it stopped being current the moment version 8 existed. The sixteen
/// entities version 6 froze are named from there, because their shape has not changed since, and the
/// two records version 7 introduced are copied below. Do not add fields to these copies and do not
/// point them back at the live classes: a change belongs to the current version and to a new stage.
enum AccountSchemaV7: VersionedSchema {
    static let versionIdentifier = Schema.Version(7, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            AccountSchemaV6.CategoryRecord.self,
            AccountSchemaV6.CommitmentRecord.self,
            AccountSchemaV6.CommitmentPauseIntervalRecord.self,
            AccountSchemaV6.WorkingAccountRecord.self,
            AccountSchemaV6.WorkingAccountEntryRecord.self,
            AccountSchemaV6.CompletedAccountSnapshotRecord.self,
            AccountSchemaV6.CompletedAccountEntrySnapshotRecord.self,
            AccountSchemaV6.AmendmentEventRecord.self,
            AccountSchemaV6.FinancialCategoryRecord.self,
            AccountSchemaV6.IncomeSourceRecord.self,
            AccountSchemaV6.ExpectedIncomeEventRecord.self,
            AccountSchemaV6.TransactionRecord.self,
            AccountSchemaV6.BudgetRecord.self,
            AccountSchemaV6.BudgetAllocationRecord.self,
            AccountSchemaV6.TransactionAmendmentRecord.self,
            AccountSchemaV6.FinancialAccountRecord.self,
            ReviewExplanationRecord.self,
            CompletedReviewRecord.self
        ]
    }

        // MARK: ReviewExplanationRecord (from Sources/Account/MonthlyReviewModels.swift)
    @Model
    final class ReviewExplanationRecord {
        @Attribute(.unique) var id: UUID
        @Attribute(.unique) var explanationKey: String
        var periodLineageKey: String
        var periodStartISO: String
        var periodEndISO: String
        var lineKey: String
        var explanationText: String
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            periodLineageKey: String,
            periodStartISO: String,
            periodEndISO: String,
            lineKey: String,
            explanationText: String,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.periodLineageKey = periodLineageKey
            self.periodStartISO = periodStartISO
            self.periodEndISO = periodEndISO
            self.lineKey = lineKey
            self.explanationKey = "\(periodLineageKey)|\(lineKey)"
            self.explanationText = explanationText
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }

        // MARK: CompletedReviewRecord (from Sources/Account/MonthlyReviewModels.swift)
    @Model
    final class CompletedReviewRecord {
        @Attribute(.unique) var id: UUID
        @Attribute(.unique) var snapshotID: UUID
        var periodLineageKey: String
        var periodStartISO: String
        var periodEndISO: String
        var completedAt: Date
        var reviewFormatVersion: Int
        var payloadJSON: String

        init(
            id: UUID = UUID(),
            snapshotID: UUID,
            periodLineageKey: String,
            periodStartISO: String,
            periodEndISO: String,
            completedAt: Date,
            reviewFormatVersion: Int = 1,
            payloadJSON: String
        ) {
            self.id = id
            self.snapshotID = snapshotID
            self.periodLineageKey = periodLineageKey
            self.periodStartISO = periodStartISO
            self.periodEndISO = periodEndISO
            self.completedAt = completedAt
            self.reviewFormatVersion = reviewFormatVersion
            self.payloadJSON = payloadJSON
        }
    }
}

/// Version 8 adds the FIN-11 savings goal record: an optional intended saving target that
/// contributions in a savings category are linked to.
///
/// Version 8 is **frozen**: it stopped being current the moment version 9 existed. The eighteen
/// entities version 6 froze are named from there, the two review records version 7 introduced are
/// named from version 7, and the one record version 8 introduced is copied below. Do not add fields to these copies and do not
/// point them back at the live classes: a change belongs to the current version and to a new stage.
enum AccountSchemaV8: VersionedSchema {
    static let versionIdentifier = Schema.Version(8, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            AccountSchemaV6.CategoryRecord.self,
            AccountSchemaV6.CommitmentRecord.self,
            AccountSchemaV6.CommitmentPauseIntervalRecord.self,
            AccountSchemaV6.WorkingAccountRecord.self,
            AccountSchemaV6.WorkingAccountEntryRecord.self,
            AccountSchemaV6.CompletedAccountSnapshotRecord.self,
            AccountSchemaV6.CompletedAccountEntrySnapshotRecord.self,
            AccountSchemaV6.AmendmentEventRecord.self,
            AccountSchemaV6.FinancialCategoryRecord.self,
            AccountSchemaV6.IncomeSourceRecord.self,
            AccountSchemaV6.ExpectedIncomeEventRecord.self,
            AccountSchemaV6.TransactionRecord.self,
            AccountSchemaV6.BudgetRecord.self,
            AccountSchemaV6.BudgetAllocationRecord.self,
            AccountSchemaV6.TransactionAmendmentRecord.self,
            AccountSchemaV6.FinancialAccountRecord.self,
            AccountSchemaV7.ReviewExplanationRecord.self,
            AccountSchemaV7.CompletedReviewRecord.self,
            SavingsGoalRecord.self
        ]
    }

        // MARK: SavingsGoalRecord (from Sources/Account/SavingsGoalModels.swift)
    @Model
    final class SavingsGoalRecord {
        @Attribute(.unique) var id: UUID
        var name: String
        var targetAmountCanonical: String?
        var currencyCode: String?
        var targetDateISO: String?
        var isArchived: Bool
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            name: String,
            targetAmountCanonical: String? = nil,
            currencyCode: String? = nil,
            targetDateISO: String? = nil,
            isArchived: Bool = false,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.name = name
            self.targetAmountCanonical = targetAmountCanonical
            self.currencyCode = currencyCode
            self.targetDateISO = targetDateISO
            self.isArchived = isArchived
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }
}

/// Version 9 adds the FIN-12 rollover event record: a closing balance carried from one period into
/// the next, signed and traceable to both periods. Additive, so the stage into it is lightweight.
///
/// Version 9 is **frozen**: it stopped being current the moment version 10 existed. No published build
/// has written a version 9 store (the newest tag is on version 7), but a build packaged from main
/// could have, so its copies are held as if one had. The eighteen entities version 6 and version 7
/// froze are named from there, the savings goal record is named from version 8, and the one record
/// version 9 introduced is copied below. Do not add fields to these copies and do not point them back
/// at the live classes: a change belongs to the current version and to a new stage.
enum AccountSchemaV9: VersionedSchema {
    static let versionIdentifier = Schema.Version(9, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            AccountSchemaV6.CategoryRecord.self,
            AccountSchemaV6.CommitmentRecord.self,
            AccountSchemaV6.CommitmentPauseIntervalRecord.self,
            AccountSchemaV6.WorkingAccountRecord.self,
            AccountSchemaV6.WorkingAccountEntryRecord.self,
            AccountSchemaV6.CompletedAccountSnapshotRecord.self,
            AccountSchemaV6.CompletedAccountEntrySnapshotRecord.self,
            AccountSchemaV6.AmendmentEventRecord.self,
            AccountSchemaV6.FinancialCategoryRecord.self,
            AccountSchemaV6.IncomeSourceRecord.self,
            AccountSchemaV6.ExpectedIncomeEventRecord.self,
            AccountSchemaV6.TransactionRecord.self,
            AccountSchemaV6.BudgetRecord.self,
            AccountSchemaV6.BudgetAllocationRecord.self,
            AccountSchemaV6.TransactionAmendmentRecord.self,
            AccountSchemaV6.FinancialAccountRecord.self,
            AccountSchemaV7.ReviewExplanationRecord.self,
            AccountSchemaV7.CompletedReviewRecord.self,
            AccountSchemaV8.SavingsGoalRecord.self,
            RolloverEventRecord.self
        ]
    }

    // MARK: RolloverEventRecord (from Sources/Account/BudgetModels.swift)
    @Model
    final class RolloverEventRecord {
        @Attribute(.unique) var id: UUID
        var categoryID: UUID
        var fromPeriodStartISO: String
        var toPeriodStartISO: String
        var amountCanonical: String
        var currencyCode: String
        var createdAt: Date

        init(
            id: UUID = UUID(),
            categoryID: UUID,
            fromPeriodStartISO: String,
            toPeriodStartISO: String,
            amountCanonical: String,
            currencyCode: String,
            createdAt: Date = .now
        ) {
            self.id = id
            self.categoryID = categoryID
            self.fromPeriodStartISO = fromPeriodStartISO
            self.toPeriodStartISO = toPeriodStartISO
            self.amountCanonical = amountCanonical
            self.currencyCode = currencyCode
            self.createdAt = createdAt
        }
    }
}

/// Version 10 adds the FIN-12 rollover rule record: the per-category choice between the default
/// reset and carrying a closing balance forward. Additive, so the stage is lightweight.
///
/// V10 is frozen like every version before it, and it has to be. V10 was the newest schema a shipped
/// build carried before V11, so a store written by that build records V10's model set. While V10
/// pointed at the live classes, V11's three defaulted fields on `TransactionRecord` silently changed
/// V10's model set too, and a store written by the shipped build stopped being recognised at all:
/// "Cannot use staged migration with an unknown model version". The copies below are the live classes
/// as that build declared them, which is V9's frozen list plus this version's own rule record.
enum AccountSchemaV10: VersionedSchema {
    static let versionIdentifier = Schema.Version(10, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            AccountSchemaV6.CategoryRecord.self,
            AccountSchemaV6.CommitmentRecord.self,
            AccountSchemaV6.CommitmentPauseIntervalRecord.self,
            AccountSchemaV6.WorkingAccountRecord.self,
            AccountSchemaV6.WorkingAccountEntryRecord.self,
            AccountSchemaV6.CompletedAccountSnapshotRecord.self,
            AccountSchemaV6.CompletedAccountEntrySnapshotRecord.self,
            AccountSchemaV6.AmendmentEventRecord.self,
            AccountSchemaV6.FinancialCategoryRecord.self,
            AccountSchemaV6.IncomeSourceRecord.self,
            AccountSchemaV6.ExpectedIncomeEventRecord.self,
            AccountSchemaV6.TransactionRecord.self,
            AccountSchemaV6.BudgetRecord.self,
            AccountSchemaV6.BudgetAllocationRecord.self,
            AccountSchemaV6.TransactionAmendmentRecord.self,
            AccountSchemaV6.FinancialAccountRecord.self,
            AccountSchemaV7.ReviewExplanationRecord.self,
            AccountSchemaV7.CompletedReviewRecord.self,
            AccountSchemaV8.SavingsGoalRecord.self,
            AccountSchemaV9.RolloverEventRecord.self,
            RolloverRuleRecord.self
        ]
    }

    // MARK: RolloverRuleRecord (from Sources/Account/BudgetModels.swift, frozen at version 10)
    @Model
    final class RolloverRuleRecord {
        @Attribute(.unique) var id: UUID
        /// One rule per category.
        @Attribute(.unique) var categoryID: UUID
        /// A `RolloverRule` raw value.
        var ruleRawValue: String
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            categoryID: UUID,
            rule: RolloverRule,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.categoryID = categoryID
            self.ruleRawValue = rule.rawValue
            self.updatedAt = updatedAt
        }
    }
}

    // MARK: ImportBatchRecord (from Sources/Account/CSVAtomicImportWriter.swift)
/// FIN-17: one import, as the store records it. The file's hash is derived data, not a copy of the
/// file: it is what lets a second import of the same statement be recognised as the same statement
/// rather than as a set of coincidentally matching movements.
@Model
final class ImportBatchRecord {
    @Attribute(.unique) var id: UUID
    /// SHA-256 of the bytes that were read, lower-case hex.
    var fileSHA256: String
    var fileByteCount: Int
    /// The parser that read the file, so a later reader can tell which rules produced these rows.
    var parserVersion: String
    /// The bank adapter that shaped the rows, when one did. Nil for the generic CSV reader.
    var adapterIdentifier: String?
    /// Records the file held, header and skipped preamble included.
    var rowCount: Int
    /// Rows this batch added to the store.
    var importedRowCount: Int
    var accountID: UUID
    var importedAt: Date

    init(
        id: UUID = UUID(),
        fileSHA256: String,
        fileByteCount: Int,
        parserVersion: String,
        adapterIdentifier: String? = nil,
        rowCount: Int,
        importedRowCount: Int,
        accountID: UUID,
        importedAt: Date = .now
    ) {
        self.id = id
        self.fileSHA256 = fileSHA256
        self.fileByteCount = fileByteCount
        self.parserVersion = parserVersion
        self.adapterIdentifier = adapterIdentifier
        self.rowCount = rowCount
        self.importedRowCount = importedRowCount
        self.accountID = accountID
        self.importedAt = importedAt
    }
}

/// Version 11 adds FIN-17's import batch record and the three provenance fields a movement carries
/// when it came from a file. Every one of those fields is defaulted, so the stage is lightweight and
/// a movement written before this version reads back exactly as it was.
enum AccountSchemaV11: VersionedSchema {
    static let versionIdentifier = Schema.Version(11, 0, 0)

    /// V11 shipped in v0.2.13xx and is frozen from here on: every entry below is a copy that
    /// existed at V11, never a live class, because a live class changes shape when it gains a field
    /// and a store V11 wrote would stop being recognised. Eighteen of the records are unchanged since
    /// the copy named here, so those copies are reused rather than duplicated.
    static var models: [any PersistentModel.Type] {
        [
            AccountSchemaV6.CategoryRecord.self,
            AccountSchemaV6.CommitmentRecord.self,
            AccountSchemaV6.CommitmentPauseIntervalRecord.self,
            AccountSchemaV6.WorkingAccountRecord.self,
            AccountSchemaV6.WorkingAccountEntryRecord.self,
            AccountSchemaV6.CompletedAccountSnapshotRecord.self,
            AccountSchemaV6.CompletedAccountEntrySnapshotRecord.self,
            AccountSchemaV6.AmendmentEventRecord.self,
            AccountSchemaV6.FinancialCategoryRecord.self,
            AccountSchemaV6.IncomeSourceRecord.self,
            AccountSchemaV6.ExpectedIncomeEventRecord.self,
            TransactionRecord.self,
            AccountSchemaV6.BudgetRecord.self,
            AccountSchemaV6.BudgetAllocationRecord.self,
            AccountSchemaV6.TransactionAmendmentRecord.self,
            AccountSchemaV6.FinancialAccountRecord.self,
            AccountSchemaV7.ReviewExplanationRecord.self,
            AccountSchemaV7.CompletedReviewRecord.self,
            AccountSchemaV8.SavingsGoalRecord.self,
            AccountSchemaV9.RolloverEventRecord.self,
            AccountSchemaV10.RolloverRuleRecord.self,
            ImportBatchRecord.self
        ]
    }

    // MARK: TransactionRecord (from Sources/Account/IncomeModels.swift, frozen at version 11)
    //
    // V11 is where FIN-17's three import fields joined the movement: the batch, the source row number
    // and the row's own values. This copy exists because of exactly that - V10 pointed at the live
    // class while the class gained fields, which is how v0.2.1139 failed to open a store written by
    // v0.2.1123 with "Cannot use staged migration with an unknown model version".
    @Model
    final class TransactionRecord {
        @Attribute(.unique) var id: UUID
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
        /// FIN-07: what the movement was, in the user's own words. A defaulted field, so the store
        /// migrates to schema V5 without a custom stage and an income receipt written by FIN-03 reads
        /// back unchanged.
        var descriptionText: String = ""
        /// FIN-19: which end of a transfer this record is, `debit` or `credit`. Nil for every other
        /// kind. A transfer pair is symmetric in shape, so this is what makes an account's balance a
        /// signed sum (FIN-02 sections 5.7 and 7). Defaulted, so it rides the V6 stage.
        var transferDirectionRawValue: String?
        var note: String?
        /// FIN-17: the import batch this movement came from, when it came from one. Defaulted, so the store
        /// climbs to schema V11 without a custom stage and every earlier movement reads back unchanged.
        var importBatchID: UUID?
        /// FIN-17: the record number of the source row in the file the batch names. With the batch's file
        /// hash this is the movement's source identity, which is what a re-import is matched on.
        var sourceRecordNumber: Int?
        /// FIN-17: what the file said for this row, and what the person corrected on it, as canonical JSON.
        /// Derived from the row as read; the file itself is never kept.
        var sourceValuesJSON: String?
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            kindRawValue: String,
            amountCanonical: String,
            currencyCode: String,
            dateISO: String,
            periodStartISO: String,
            periodEndISO: String,
            accountID: UUID? = nil,
            categoryID: UUID? = nil,
            linkedExpectedEventID: UUID? = nil,
            linkedCommitmentID: UUID? = nil,
            linkedSavingsGoalID: UUID? = nil,
            linkedTransactionID: UUID? = nil,
            conversionEvidenceJSON: String? = nil,
            transferDirectionRawValue: String? = nil,
            descriptionText: String = "",
            note: String? = nil,
            importBatchID: UUID? = nil,
            sourceRecordNumber: Int? = nil,
            sourceValuesJSON: String? = nil,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.kindRawValue = kindRawValue
            self.amountCanonical = amountCanonical
            self.currencyCode = currencyCode
            self.dateISO = dateISO
            self.periodStartISO = periodStartISO
            self.periodEndISO = periodEndISO
            self.accountID = accountID
            self.categoryID = categoryID
            self.linkedExpectedEventID = linkedExpectedEventID
            self.linkedCommitmentID = linkedCommitmentID
            self.linkedSavingsGoalID = linkedSavingsGoalID
            self.linkedTransactionID = linkedTransactionID
            self.conversionEvidenceJSON = conversionEvidenceJSON
            self.transferDirectionRawValue = transferDirectionRawValue
            self.descriptionText = descriptionText
            self.note = note
            self.importBatchID = importBatchID
            self.sourceRecordNumber = sourceRecordNumber
            self.sourceValuesJSON = sourceValuesJSON
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        var kind: TransactionKind? { TransactionKind(rawValue: kindRawValue) }

        var amount: DecimalAmount? { try? DecimalAmount(value: amountCanonical, currencyCode: currencyCode) }

        var date: CivilDate? { try? CivilDate(iso8601: dateISO) }

        /// Which end of a transfer this record is, when it is one.
        var transferDirection: TransferDirection? {
            guard let raw = transferDirectionRawValue else { return nil }
            return TransferDirection(rawValue: raw)
        }

        /// The period the movement belongs to, as stored on the record (PRD-002 rule 4.1).
        var period: AccountingPeriod? {
            guard let start = try? CivilDate(iso8601: periodStartISO),
                  let end = try? CivilDate(iso8601: periodEndISO) else { return nil }
            return try? AccountingPeriod(startDate: start, endDate: end)
        }
    }

    // MARK: ImportBatchRecord (from Sources/Account/AccountModels.swift, frozen at version 11)
    @Model
    final class ImportBatchRecord {
        @Attribute(.unique) var id: UUID
        /// SHA-256 of the bytes that were read, lower-case hex.
        var fileSHA256: String
        var fileByteCount: Int
        /// The parser that read the file, so a later reader can tell which rules produced these rows.
        var parserVersion: String
        /// The bank adapter that shaped the rows, when one did. Nil for the generic CSV reader.
        var adapterIdentifier: String?
        /// Records the file held, header and skipped preamble included.
        var rowCount: Int
        /// Rows this batch added to the store.
        var importedRowCount: Int
        var accountID: UUID
        var importedAt: Date

        init(
            id: UUID = UUID(),
            fileSHA256: String,
            fileByteCount: Int,
            parserVersion: String,
            adapterIdentifier: String? = nil,
            rowCount: Int,
            importedRowCount: Int,
            accountID: UUID,
            importedAt: Date = .now
        ) {
            self.id = id
            self.fileSHA256 = fileSHA256
            self.fileByteCount = fileByteCount
            self.parserVersion = parserVersion
            self.adapterIdentifier = adapterIdentifier
            self.rowCount = rowCount
            self.importedRowCount = importedRowCount
            self.accountID = accountID
            self.importedAt = importedAt
        }
    }
}

/// Category Intelligence Stage 2 (#262): the durable records the later stages learn from and review.
///
/// V12 shipped in v0.2.1325 and is frozen from here on. Every entry below is a copy that existed at
/// V12, never a live class, for the reason the alias further down spells out: a shipped store records
/// the model set of the version that wrote it, and a live class changes shape the moment it gains a
/// field. Twenty-two of V12's entities are unchanged since the copy named here, so those copies are
/// reused; the three Category Intelligence records were introduced at V12 and are copied here.
enum AccountSchemaV12: VersionedSchema {
    static let versionIdentifier = Schema.Version(12, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            AccountSchemaV6.CategoryRecord.self,
            AccountSchemaV6.CommitmentRecord.self,
            AccountSchemaV6.CommitmentPauseIntervalRecord.self,
            AccountSchemaV6.WorkingAccountRecord.self,
            AccountSchemaV6.WorkingAccountEntryRecord.self,
            AccountSchemaV6.CompletedAccountSnapshotRecord.self,
            AccountSchemaV6.CompletedAccountEntrySnapshotRecord.self,
            AccountSchemaV6.AmendmentEventRecord.self,
            AccountSchemaV6.FinancialCategoryRecord.self,
            AccountSchemaV6.IncomeSourceRecord.self,
            AccountSchemaV6.ExpectedIncomeEventRecord.self,
            AccountSchemaV11.TransactionRecord.self,
            AccountSchemaV6.BudgetRecord.self,
            AccountSchemaV6.BudgetAllocationRecord.self,
            AccountSchemaV6.TransactionAmendmentRecord.self,
            AccountSchemaV6.FinancialAccountRecord.self,
            AccountSchemaV7.ReviewExplanationRecord.self,
            AccountSchemaV7.CompletedReviewRecord.self,
            AccountSchemaV8.SavingsGoalRecord.self,
            AccountSchemaV9.RolloverEventRecord.self,
            AccountSchemaV10.RolloverRuleRecord.self,
            AccountSchemaV11.ImportBatchRecord.self,
            CategoryRuleRecord.self,
            CategoryCandidateRecord.self,
            CategorySuggestionRecord.self
        ]
    }

    // MARK: Category Intelligence records (from Sources/Account/CategoryIntelligenceModels.swift,
    // frozen at version 12)
    //
    // V12 is where these three arrived, so it holds the copies: a store written by a V12 build
    // records these shapes, and the live classes must be free to grow without changing them.

    @Model
    final class CategoryRuleRecord {
        @Attribute(.unique) var id: UUID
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

        init(
            id: UUID,
            scopeRawValue: String,
            accountID: UUID?,
            transactionKindRawValue: String,
            matchPattern: String,
            targetCategoryID: UUID,
            isEnabled: Bool,
            provenanceRawValue: String,
            evidenceJSON: String?,
            isSuppressed: Bool,
            createdAt: Date,
            updatedAt: Date
        ) {
            self.id = id
            self.scopeRawValue = scopeRawValue
            self.accountID = accountID
            self.transactionKindRawValue = transactionKindRawValue
            self.matchPattern = matchPattern
            self.targetCategoryID = targetCategoryID
            self.isEnabled = isEnabled
            self.provenanceRawValue = provenanceRawValue
            self.evidenceJSON = evidenceJSON
            self.isSuppressed = isSuppressed
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }

    @Model
    final class CategoryCandidateRecord {
        @Attribute(.unique) var id: UUID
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

        init(
            id: UUID,
            transactionKindRawValue: String,
            amountCanonical: String,
            currencyCode: String,
            dateISO: String,
            descriptionText: String,
            accountID: UUID?,
            sourceContextJSON: String?,
            committedTransactionID: UUID?,
            createdAt: Date,
            updatedAt: Date
        ) {
            self.id = id
            self.transactionKindRawValue = transactionKindRawValue
            self.amountCanonical = amountCanonical
            self.currencyCode = currencyCode
            self.dateISO = dateISO
            self.descriptionText = descriptionText
            self.accountID = accountID
            self.sourceContextJSON = sourceContextJSON
            self.committedTransactionID = committedTransactionID
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }

    @Model
    final class CategorySuggestionRecord {
        @Attribute(.unique) var id: UUID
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

        init(
            id: UUID,
            candidateID: UUID,
            proposedCategoryID: UUID?,
            proposedNewCategoryName: String?,
            evidenceJSON: String?,
            confidenceBandRawValue: String,
            statusRawValue: String,
            operationID: UUID,
            committedTransactionID: UUID?,
            outcomeErrorText: String?,
            createdAt: Date,
            updatedAt: Date
        ) {
            self.id = id
            self.candidateID = candidateID
            self.proposedCategoryID = proposedCategoryID
            self.proposedNewCategoryName = proposedNewCategoryName
            self.evidenceJSON = evidenceJSON
            self.confidenceBandRawValue = confidenceBandRawValue
            self.statusRawValue = statusRawValue
            self.operationID = operationID
            self.committedTransactionID = committedTransactionID
            self.outcomeErrorText = outcomeErrorText
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }
}

/// Category Intelligence Stage 2 (#262) part B: the category metadata fields, and the version every
/// container opens from here.
///
/// V13 adds three defaulted fields to `FinancialCategoryRecord` and nothing else, so the V12 to V13
/// stage is lightweight. It exists because V12 shipped: a V12 store was written against the shape
/// `FinancialCategoryRecord` had before these fields, and adding them under V12 would change the model
/// set of a version already in the wild, which is how v0.2.1139 failed to open a v0.2.1123 store.
enum AccountSchemaV13: VersionedSchema {
    static let versionIdentifier = Schema.Version(13, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            CategoryRecord.self,
            CommitmentRecord.self,
            CommitmentPauseIntervalRecord.self,
            WorkingAccountRecord.self,
            WorkingAccountEntryRecord.self,
            CompletedAccountSnapshotRecord.self,
            CompletedAccountEntrySnapshotRecord.self,
            AmendmentEventRecord.self,
            FinancialCategoryRecord.self,
            IncomeSourceRecord.self,
            ExpectedIncomeEventRecord.self,
            TransactionRecord.self,
            BudgetRecord.self,
            BudgetAllocationRecord.self,
            TransactionAmendmentRecord.self,
            FinancialAccountRecord.self,
            ReviewExplanationRecord.self,
            CompletedReviewRecord.self,
            SavingsGoalRecord.self,
            RolloverEventRecord.self,
            RolloverRuleRecord.self,
            ImportBatchRecord.self,
            CategoryRuleRecord.self,
            CategoryCandidateRecord.self,
            CategorySuggestionRecord.self
        ]
    }

    // MARK: Frozen copies of every entity version 13 lists (from the live definitions)
    // MARK: CategoryRecord (from Sources/Account/AccountModels.swift)
    @Model
    final class CategoryRecord {
        @Attribute(.unique) var id: UUID
        var kindRawValue: String
        var canonicalKey: String?
        var name: String
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            kindRawValue: String,
            canonicalKey: String? = nil,
            name: String,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.kindRawValue = kindRawValue
            self.canonicalKey = canonicalKey
            self.name = name
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }

    // MARK: CommitmentRecord (from Sources/Account/AccountModels.swift)
    @Model
    final class CommitmentRecord {
        @Attribute(.unique) var id: UUID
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

        init(
            id: UUID = UUID(),
            name: String,
            categoryID: UUID,
            kindRawValue: String,
            dueDateISO: String? = nil,
            activationDateISO: String? = nil,
            recurrenceFrequencyRawValue: String? = nil,
            recurrenceInterval: Int? = nil,
            recurrenceAnchorISO: String? = nil,
            recurrenceAnchorDay: Int? = nil,
            recurrenceAnchorMonth: Int? = nil,
            amountCanonical: String? = nil,
            currencyCode: String? = nil,
            note: String? = nil,
            createdAt: Date = .now,
            updatedAt: Date = .now,
            effectiveEndDateISO: String? = nil
        ) {
            self.id = id
            self.name = name
            self.categoryID = categoryID
            self.kindRawValue = kindRawValue
            self.dueDateISO = dueDateISO
            self.activationDateISO = activationDateISO
            self.recurrenceFrequencyRawValue = recurrenceFrequencyRawValue
            self.recurrenceInterval = recurrenceInterval
            self.recurrenceAnchorISO = recurrenceAnchorISO
            self.recurrenceAnchorDay = recurrenceAnchorDay
            self.recurrenceAnchorMonth = recurrenceAnchorMonth
            self.amountCanonical = amountCanonical
            self.currencyCode = currencyCode
            self.note = note
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.effectiveEndDateISO = effectiveEndDateISO
        }

        var isEnded: Bool { effectiveEndDateISO != nil }
    }

    // MARK: CommitmentPauseIntervalRecord (from Sources/Account/AccountModels.swift)
    @Model
    final class CommitmentPauseIntervalRecord {
        @Attribute(.unique) var id: UUID
        var commitmentID: UUID
        var startDateISO: String
        /// Exclusive end date; nil means the pause is currently open.
        var endDateISO: String?
        var createdAt: Date

        init(
            id: UUID = UUID(),
            commitmentID: UUID,
            startDateISO: String,
            endDateISO: String? = nil,
            createdAt: Date = .now
        ) {
            self.id = id
            self.commitmentID = commitmentID
            self.startDateISO = startDateISO
            self.endDateISO = endDateISO
            self.createdAt = createdAt
        }
    }

    // MARK: WorkingAccountRecord (from Sources/Account/AccountModels.swift)
    @Model
    final class WorkingAccountRecord {
        @Attribute(.unique) var id: UUID
        var calendarIdentity: String
        var periodLineageKey: String
        @Attribute(.unique) var versionKey: String
        var periodStartDateISO: String
        var periodEndDateISO: String
        var versionNumber: Int
        var statusRawValue: String
        var parentSnapshotID: UUID?
        var startedAt: Date
        var updatedAt: Date
        var completedSnapshotID: UUID?

        init(
            id: UUID = UUID(),
            calendarIdentity: String = "primary",
            periodStartDateISO: String,
            periodEndDateISO: String,
            versionNumber: Int = 1,
            statusRawValue: String = "inProgress",
            parentSnapshotID: UUID? = nil,
            startedAt: Date = .now,
            updatedAt: Date = .now,
            completedSnapshotID: UUID? = nil
        ) {
            self.id = id
            self.calendarIdentity = calendarIdentity
            self.periodStartDateISO = periodStartDateISO
            self.periodEndDateISO = periodEndDateISO
            let lineageKey = Self.makePeriodLineageKey(
                calendarIdentity: calendarIdentity,
                startDateISO: periodStartDateISO,
                endDateISO: periodEndDateISO
            )
            self.periodLineageKey = lineageKey
            self.versionNumber = versionNumber
            self.versionKey = "\(lineageKey)|v\(versionNumber)"
            self.statusRawValue = statusRawValue
            self.parentSnapshotID = parentSnapshotID
            self.startedAt = startedAt
            self.updatedAt = updatedAt
            self.completedSnapshotID = completedSnapshotID
        }

        static func makePeriodLineageKey(
            calendarIdentity: String,
            startDateISO: String,
            endDateISO: String
        ) -> String {
            "\(calendarIdentity)|\(startDateISO)|\(endDateISO)"
        }
    }

    // MARK: WorkingAccountEntryRecord (from Sources/Account/AccountModels.swift)
    @Model
    final class WorkingAccountEntryRecord {
        @Attribute(.unique) var id: UUID
        var workingAccountID: UUID
        var commitmentID: UUID
        @Attribute(.unique) var entryKey: String
        var answerRawValue: String?
        var note: String?
        var lastSavedAt: Date?

        init(
            id: UUID = UUID(),
            workingAccountID: UUID,
            commitmentID: UUID,
            answerRawValue: String? = nil,
            note: String? = nil,
            lastSavedAt: Date? = nil
        ) {
            self.id = id
            self.workingAccountID = workingAccountID
            self.commitmentID = commitmentID
            self.entryKey = "\(workingAccountID.uuidString)|\(commitmentID.uuidString)"
            self.answerRawValue = answerRawValue
            self.note = note
            self.lastSavedAt = lastSavedAt
        }
    }

    // MARK: CompletedAccountEntrySnapshotRecord (from Sources/Account/AccountModels.swift)
    @Model
    final class CompletedAccountEntrySnapshotRecord {
        @Attribute(.unique) var id: UUID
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
        /// Whether the source commitment was ended at the moment this version completed.
        /// The amendment view shows this frozen value, so ending a commitment AFTER
        /// completion can never change what a historical entry displays.
        var sourceWasEndedAtCompletion: Bool
        var snapshotFormatVersion: Int

        init(
            id: UUID = UUID(),
            snapshotID: UUID,
            originalCommitmentID: UUID,
            commitmentName: String,
            commitmentKindRawValue: String,
            categoryID: UUID,
            categoryLabel: String,
            dueDateISO: String? = nil,
            recurrenceFrequencyRawValue: String? = nil,
            recurrenceAnchorISO: String? = nil,
            eligibleOccurrenceDatesJSON: String = "[]",
            amountCanonical: String? = nil,
            currencyCode: String? = nil,
            answerRawValue: String,
            note: String? = nil,
            convertedAmountCanonical: String? = nil,
            targetCurrencyCode: String? = nil,
            conversionEvidenceJSON: String? = nil,
            sourceWasEndedAtCompletion: Bool = false,
            snapshotFormatVersion: Int = 1
        ) {
            self.id = id
            self.snapshotID = snapshotID
            self.originalCommitmentID = originalCommitmentID
            self.commitmentName = commitmentName
            self.commitmentKindRawValue = commitmentKindRawValue
            self.categoryID = categoryID
            self.categoryLabel = categoryLabel
            self.dueDateISO = dueDateISO
            self.recurrenceFrequencyRawValue = recurrenceFrequencyRawValue
            self.recurrenceAnchorISO = recurrenceAnchorISO
            self.eligibleOccurrenceDatesJSON = eligibleOccurrenceDatesJSON
            self.amountCanonical = amountCanonical
            self.currencyCode = currencyCode
            self.answerRawValue = answerRawValue
            self.note = note
            self.convertedAmountCanonical = convertedAmountCanonical
            self.targetCurrencyCode = targetCurrencyCode
            self.conversionEvidenceJSON = conversionEvidenceJSON
            self.sourceWasEndedAtCompletion = sourceWasEndedAtCompletion
            self.snapshotFormatVersion = snapshotFormatVersion
        }
    }

    // MARK: AmendmentEventRecord (from Sources/Account/AccountModels.swift)
    @Model
    final class AmendmentEventRecord {
        @Attribute(.unique) var id: UUID
        var periodLineageKey: String
        var fromSnapshotID: UUID?
        var toSnapshotID: UUID?
        var workingAccountID: UUID
        var occurredAt: Date
        /// Versioned JSON containing typed/canonical before and after values.
        var fieldChangesJSON: String

        init(
            id: UUID = UUID(),
            periodLineageKey: String,
            fromSnapshotID: UUID? = nil,
            toSnapshotID: UUID? = nil,
            workingAccountID: UUID,
            occurredAt: Date = .now,
            fieldChangesJSON: String
        ) {
            self.id = id
            self.periodLineageKey = periodLineageKey
            self.fromSnapshotID = fromSnapshotID
            self.toSnapshotID = toSnapshotID
            self.workingAccountID = workingAccountID
            self.occurredAt = occurredAt
            self.fieldChangesJSON = fieldChangesJSON
        }
    }

    // MARK: FinancialCategoryRecord (from Sources/Account/AccountModels.swift)
    final class FinancialCategoryRecord {
            @Attribute(.unique) var id: UUID
            var name: String
            var kindRawValue: String
            var expenseNatureRawValue: String?
            var canonicalKey: String?
            var isArchived: Bool
            var sortOrder: Int
            var createdAt: Date
            var updatedAt: Date

            init(
                id: UUID = UUID(),
                name: String,
                kindRawValue: String,
                expenseNatureRawValue: String? = nil,
                canonicalKey: String? = nil,
                isArchived: Bool = false,
                sortOrder: Int,
                createdAt: Date = .now,
                updatedAt: Date = .now
            ) {
                self.id = id
                self.name = name
                self.kindRawValue = kindRawValue
                self.expenseNatureRawValue = expenseNatureRawValue
                self.canonicalKey = canonicalKey
                self.isArchived = isArchived
                self.sortOrder = sortOrder
                self.createdAt = createdAt
                self.updatedAt = updatedAt
            }

            var kind: FinancialCategoryKind? {
                FinancialCategoryKind(rawValue: kindRawValue)
            }

            var expenseNature: FinancialCategoryExpenseNature? {
                expenseNatureRawValue.flatMap(FinancialCategoryExpenseNature.init(rawValue:))
            }

            var isDefault: Bool { canonicalKey != nil }
        }

    // MARK: IncomeSourceRecord (from Sources/Account/AccountModels.swift)
    final class IncomeSourceRecord {
            @Attribute(.unique) var id: UUID
            var name: String
            var expectedAmountCanonical: String?
            var expectedCurrencyCode: String?
            var frequencyRawValue: String
            var nextExpectedDateISO: String?
            var isEnded: Bool
            var endedDateISO: String?
            var createdAt: Date
            var updatedAt: Date

            init(
                id: UUID = UUID(),
                name: String,
                expectedAmountCanonical: String? = nil,
                expectedCurrencyCode: String? = nil,
                frequencyRawValue: String,
                nextExpectedDateISO: String? = nil,
                isEnded: Bool = false,
                endedDateISO: String? = nil,
                createdAt: Date = .now,
                updatedAt: Date = .now
            ) {
                self.id = id
                self.name = name
                self.expectedAmountCanonical = expectedAmountCanonical
                self.expectedCurrencyCode = expectedCurrencyCode
                self.frequencyRawValue = frequencyRawValue
                self.nextExpectedDateISO = nextExpectedDateISO
                self.isEnded = isEnded
                self.endedDateISO = endedDateISO
                self.createdAt = createdAt
                self.updatedAt = updatedAt
            }

            var frequency: IncomeFrequency? { IncomeFrequency(rawValue: frequencyRawValue) }

            var expectedAmount: DecimalAmount? {
                guard let expectedAmountCanonical, let expectedCurrencyCode else { return nil }
                return try? DecimalAmount(value: expectedAmountCanonical, currencyCode: expectedCurrencyCode)
            }

            /// A source with no next expected date is paused: alive, with history, producing nothing new.
            var isPaused: Bool { !isEnded && nextExpectedDateISO == nil }
        }

    // MARK: ExpectedIncomeEventRecord (from Sources/Account/AccountModels.swift)
    final class ExpectedIncomeEventRecord {
            @Attribute(.unique) var id: UUID
            var sourceID: UUID?
            var expectedDateISO: String
            var periodStartISO: String
            var periodEndISO: String
            var expectedAmountCanonical: String?
            var currencyCode: String?
            var note: String?
            var createdAt: Date
            var updatedAt: Date

            init(
                id: UUID = UUID(),
                sourceID: UUID? = nil,
                expectedDateISO: String,
                periodStartISO: String,
                periodEndISO: String,
                expectedAmountCanonical: String? = nil,
                currencyCode: String? = nil,
                note: String? = nil,
                createdAt: Date = .now,
                updatedAt: Date = .now
            ) {
                self.id = id
                self.sourceID = sourceID
                self.expectedDateISO = expectedDateISO
                self.periodStartISO = periodStartISO
                self.periodEndISO = periodEndISO
                self.expectedAmountCanonical = expectedAmountCanonical
                self.currencyCode = currencyCode
                self.note = note
                self.createdAt = createdAt
                self.updatedAt = updatedAt
            }

            var expectedDate: CivilDate? { try? CivilDate(iso8601: expectedDateISO) }

            var expectedAmount: DecimalAmount? {
                guard let expectedAmountCanonical, let currencyCode else { return nil }
                return try? DecimalAmount(value: expectedAmountCanonical, currencyCode: currencyCode)
            }
        }

    // MARK: TransactionRecord (from Sources/Account/AccountModels.swift)
    final class TransactionRecord {
            @Attribute(.unique) var id: UUID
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
            var note: String?
            var createdAt: Date
            var updatedAt: Date

            init(
                id: UUID = UUID(),
                kindRawValue: String,
                amountCanonical: String,
                currencyCode: String,
                dateISO: String,
                periodStartISO: String,
                periodEndISO: String,
                accountID: UUID? = nil,
                categoryID: UUID? = nil,
                linkedExpectedEventID: UUID? = nil,
                linkedCommitmentID: UUID? = nil,
                linkedSavingsGoalID: UUID? = nil,
                linkedTransactionID: UUID? = nil,
                conversionEvidenceJSON: String? = nil,
                note: String? = nil,
                createdAt: Date = .now,
                updatedAt: Date = .now
            ) {
                self.id = id
                self.kindRawValue = kindRawValue
                self.amountCanonical = amountCanonical
                self.currencyCode = currencyCode
                self.dateISO = dateISO
                self.periodStartISO = periodStartISO
                self.periodEndISO = periodEndISO
                self.accountID = accountID
                self.categoryID = categoryID
                self.linkedExpectedEventID = linkedExpectedEventID
                self.linkedCommitmentID = linkedCommitmentID
                self.linkedSavingsGoalID = linkedSavingsGoalID
                self.linkedTransactionID = linkedTransactionID
                self.conversionEvidenceJSON = conversionEvidenceJSON
                self.note = note
                self.createdAt = createdAt
                self.updatedAt = updatedAt
            }

            var kind: TransactionKind? { TransactionKind(rawValue: kindRawValue) }

            var amount: DecimalAmount? { try? DecimalAmount(value: amountCanonical, currencyCode: currencyCode) }

            var date: CivilDate? { try? CivilDate(iso8601: dateISO) }
        }

    // MARK: BudgetRecord (from Sources/Account/AccountModels.swift)
    final class BudgetRecord {
            @Attribute(.unique) var id: UUID
            var periodStartISO: String
            var periodEndISO: String
            var statusRawValue: String
            var completedAt: Date?
            var completedSnapshotID: UUID?
            var createdAt: Date
            var updatedAt: Date

            init(
                id: UUID = UUID(),
                periodStartISO: String,
                periodEndISO: String,
                statusRawValue: String = BudgetStatus.open.rawValue,
                completedAt: Date? = nil,
                completedSnapshotID: UUID? = nil,
                createdAt: Date = .now,
                updatedAt: Date = .now
            ) {
                self.id = id
                self.periodStartISO = periodStartISO
                self.periodEndISO = periodEndISO
                self.statusRawValue = statusRawValue
                self.completedAt = completedAt
                self.completedSnapshotID = completedSnapshotID
                self.createdAt = createdAt
                self.updatedAt = updatedAt
            }

            var status: BudgetStatus? { BudgetStatus(rawValue: statusRawValue) }

            var isCompleted: Bool { statusRawValue == BudgetStatus.completed.rawValue }

            var periodStart: CivilDate? { try? CivilDate(iso8601: periodStartISO) }

            var periodEnd: CivilDate? { try? CivilDate(iso8601: periodEndISO) }

            var period: AccountingPeriod? {
                guard let periodStart, let periodEnd else { return nil }
                return try? AccountingPeriod(startDate: periodStart, endDate: periodEnd)
            }
        }

    // MARK: BudgetAllocationRecord (from Sources/Account/AccountModels.swift)
    final class BudgetAllocationRecord {
            @Attribute(.unique) var id: UUID
            var budgetID: UUID
            var categoryID: UUID
            var amountCanonical: String
            var currencyCode: String
            var note: String?
            var createdAt: Date
            var updatedAt: Date

            init(
                id: UUID = UUID(),
                budgetID: UUID,
                categoryID: UUID,
                amountCanonical: String,
                currencyCode: String,
                note: String? = nil,
                createdAt: Date = .now,
                updatedAt: Date = .now
            ) {
                self.id = id
                self.budgetID = budgetID
                self.categoryID = categoryID
                self.amountCanonical = amountCanonical
                self.currencyCode = currencyCode
                self.note = note
                self.createdAt = createdAt
                self.updatedAt = updatedAt
            }

            var amount: DecimalAmount? {
                try? DecimalAmount(value: amountCanonical, currencyCode: currencyCode)
            }
        }

    // MARK: TransactionAmendmentRecord (from Sources/Account/AccountModels.swift)
    final class TransactionAmendmentRecord {
            @Attribute(.unique) var id: UUID
            /// The movement corrected. For a removed movement this is the id it had.
            var transactionID: UUID
            /// The period the correction belongs to: the period the movement was in when it was corrected.
            var periodStartISO: String
            var periodEndISO: String
            var kindRawValue: String
            /// Why the user corrected a closed period. Required, so an audit row always says why.
            var reason: String
            var occurredAt: Date
            /// The movement as it stood, canonical JSON. Absent when the amendment added it.
            var beforeJSON: String?
            /// The movement as it stands, canonical JSON. Absent when the amendment removed it.
            var afterJSON: String?
            /// The field names that changed, sorted. Absent when nothing existed on one side.
            var changedFieldsJSON: String?

            init(
                id: UUID = UUID(),
                transactionID: UUID,
                periodStartISO: String,
                periodEndISO: String,
                kindRawValue: String,
                reason: String,
                occurredAt: Date = .now,
                beforeJSON: String? = nil,
                afterJSON: String? = nil,
                changedFieldsJSON: String? = nil
            ) {
                self.id = id
                self.transactionID = transactionID
                self.periodStartISO = periodStartISO
                self.periodEndISO = periodEndISO
                self.kindRawValue = kindRawValue
                self.reason = reason
                self.occurredAt = occurredAt
                self.beforeJSON = beforeJSON
                self.afterJSON = afterJSON
                self.changedFieldsJSON = changedFieldsJSON
            }

            var kind: TransactionAmendmentKind? { TransactionAmendmentKind(rawValue: kindRawValue) }

            var changedFields: [String] {
                guard let json = changedFieldsJSON, let data = json.data(using: .utf8) else { return [] }
                return (try? JSONDecoder().decode([String].self, from: data)) ?? []
            }

            var period: AccountingPeriod? {
                guard let start = try? CivilDate(iso8601: periodStartISO),
                      let end = try? CivilDate(iso8601: periodEndISO) else { return nil }
                return try? AccountingPeriod(startDate: start, endDate: end)
            }
        }

    // MARK: FinancialAccountRecord (from Sources/Account/AccountModels.swift)
    final class FinancialAccountRecord {
            @Attribute(.unique) var id: UUID
            var name: String
            var kindRawValue: String
            var currencyCode: String
            /// Absent means no opening balance was recorded: shown as unavailable, never as zero.
            var openingBalanceCanonical: String?
            var openingBalanceDateISO: String?
            var isArchived: Bool
            var createdAt: Date
            var updatedAt: Date

            init(
                id: UUID = UUID(),
                name: String,
                kindRawValue: String,
                currencyCode: String,
                openingBalanceCanonical: String? = nil,
                openingBalanceDateISO: String? = nil,
                isArchived: Bool = false,
                createdAt: Date = .now,
                updatedAt: Date = .now
            ) {
                self.id = id
                self.name = name
                self.kindRawValue = kindRawValue
                self.currencyCode = currencyCode
                self.openingBalanceCanonical = openingBalanceCanonical
                self.openingBalanceDateISO = openingBalanceDateISO
                self.isArchived = isArchived
                self.createdAt = createdAt
                self.updatedAt = updatedAt
            }

            var kind: FinancialAccountKind? { FinancialAccountKind(rawValue: kindRawValue) }

            var openingBalance: DecimalAmount? {
                guard let canonical = openingBalanceCanonical else { return nil }
                return try? DecimalAmount(value: canonical, currencyCode: currencyCode)
            }

            var openingBalanceDate: CivilDate? {
                guard let iso = openingBalanceDateISO else { return nil }
                return try? CivilDate(iso8601: iso)
            }
        }

    // MARK: ReviewExplanationRecord (from Sources/Account/AccountModels.swift)
    final class ReviewExplanationRecord {
            @Attribute(.unique) var id: UUID
            @Attribute(.unique) var explanationKey: String
            var periodLineageKey: String
            var periodStartISO: String
            var periodEndISO: String
            var lineKey: String
            var explanationText: String
            var createdAt: Date
            var updatedAt: Date

            init(
                id: UUID = UUID(),
                periodLineageKey: String,
                periodStartISO: String,
                periodEndISO: String,
                lineKey: String,
                explanationText: String,
                createdAt: Date = .now,
                updatedAt: Date = .now
            ) {
                self.id = id
                self.periodLineageKey = periodLineageKey
                self.periodStartISO = periodStartISO
                self.periodEndISO = periodEndISO
                self.lineKey = lineKey
                self.explanationKey = "\(periodLineageKey)|\(lineKey)"
                self.explanationText = explanationText
                self.createdAt = createdAt
                self.updatedAt = updatedAt
            }
        }

    // MARK: CompletedReviewRecord (from Sources/Account/AccountModels.swift)
    final class CompletedReviewRecord {
            @Attribute(.unique) var id: UUID
            @Attribute(.unique) var snapshotID: UUID
            var periodLineageKey: String
            var periodStartISO: String
            var periodEndISO: String
            var completedAt: Date
            var reviewFormatVersion: Int
            var payloadJSON: String

            init(
                id: UUID = UUID(),
                snapshotID: UUID,
                periodLineageKey: String,
                periodStartISO: String,
                periodEndISO: String,
                completedAt: Date,
                reviewFormatVersion: Int = 1,
                payloadJSON: String
            ) {
                self.id = id
                self.snapshotID = snapshotID
                self.periodLineageKey = periodLineageKey
                self.periodStartISO = periodStartISO
                self.periodEndISO = periodEndISO
                self.completedAt = completedAt
                self.reviewFormatVersion = reviewFormatVersion
                self.payloadJSON = payloadJSON
            }
        }

    // MARK: SavingsGoalRecord (from Sources/Account/AccountModels.swift)
    final class SavingsGoalRecord {
            @Attribute(.unique) var id: UUID
            var name: String
            var targetAmountCanonical: String?
            var currencyCode: String?
            var targetDateISO: String?
            var isArchived: Bool
            var createdAt: Date
            var updatedAt: Date

            init(
                id: UUID = UUID(),
                name: String,
                targetAmountCanonical: String? = nil,
                currencyCode: String? = nil,
                targetDateISO: String? = nil,
                isArchived: Bool = false,
                createdAt: Date = .now,
                updatedAt: Date = .now
            ) {
                self.id = id
                self.name = name
                self.targetAmountCanonical = targetAmountCanonical
                self.currencyCode = currencyCode
                self.targetDateISO = targetDateISO
                self.isArchived = isArchived
                self.createdAt = createdAt
                self.updatedAt = updatedAt
            }
        }

    // MARK: RolloverEventRecord (from Sources/Account/AccountModels.swift)
    final class RolloverEventRecord {
            @Attribute(.unique) var id: UUID
            var categoryID: UUID
            var fromPeriodStartISO: String
            var toPeriodStartISO: String
            var amountCanonical: String
            var currencyCode: String
            var createdAt: Date

            init(
                id: UUID = UUID(),
                categoryID: UUID,
                fromPeriodStartISO: String,
                toPeriodStartISO: String,
                amountCanonical: String,
                currencyCode: String,
                createdAt: Date = .now
            ) {
                self.id = id
                self.categoryID = categoryID
                self.fromPeriodStartISO = fromPeriodStartISO
                self.toPeriodStartISO = toPeriodStartISO
                self.amountCanonical = amountCanonical
                self.currencyCode = currencyCode
                self.createdAt = createdAt
            }
        }

    // MARK: RolloverRuleRecord (from Sources/Account/AccountModels.swift)
    final class RolloverRuleRecord {
            @Attribute(.unique) var id: UUID
            /// One rule per category.
            @Attribute(.unique) var categoryID: UUID
            /// A `RolloverRule` raw value.
            var ruleRawValue: String
            var updatedAt: Date

            init(
                id: UUID = UUID(),
                categoryID: UUID,
                rule: RolloverRule,
                updatedAt: Date = .now
            ) {
                self.id = id
                self.categoryID = categoryID
                self.ruleRawValue = rule.rawValue
                self.updatedAt = updatedAt
            }
        }

    // MARK: ImportBatchRecord (from Sources/Account/AccountModels.swift)
    @Model
    final class ImportBatchRecord {
        @Attribute(.unique) var id: UUID
        /// SHA-256 of the bytes that were read, lower-case hex.
        var fileSHA256: String
        var fileByteCount: Int
        /// The parser that read the file, so a later reader can tell which rules produced these rows.
        var parserVersion: String
        /// The bank adapter that shaped the rows, when one did. Nil for the generic CSV reader.
        var adapterIdentifier: String?
        /// Records the file held, header and skipped preamble included.
        var rowCount: Int
        /// Rows this batch added to the store.
        var importedRowCount: Int
        var accountID: UUID
        var importedAt: Date

        init(
            id: UUID = UUID(),
            fileSHA256: String,
            fileByteCount: Int,
            parserVersion: String,
            adapterIdentifier: String? = nil,
            rowCount: Int,
            importedRowCount: Int,
            accountID: UUID,
            importedAt: Date = .now
        ) {
            self.id = id
            self.fileSHA256 = fileSHA256
            self.fileByteCount = fileByteCount
            self.parserVersion = parserVersion
            self.adapterIdentifier = adapterIdentifier
            self.rowCount = rowCount
            self.importedRowCount = importedRowCount
            self.accountID = accountID
            self.importedAt = importedAt
        }
    }

    // MARK: CategoryRuleRecord (from Sources/Account/AccountModels.swift)
    final class CategoryRuleRecord {
            @Attribute(.unique) var id: UUID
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

            init(
                id: UUID,
                scopeRawValue: String,
                accountID: UUID?,
                transactionKindRawValue: String,
                matchPattern: String,
                targetCategoryID: UUID,
                isEnabled: Bool,
                provenanceRawValue: String,
                evidenceJSON: String?,
                isSuppressed: Bool,
                createdAt: Date,
                updatedAt: Date
            ) {
                self.id = id
                self.scopeRawValue = scopeRawValue
                self.accountID = accountID
                self.transactionKindRawValue = transactionKindRawValue
                self.matchPattern = matchPattern
                self.targetCategoryID = targetCategoryID
                self.isEnabled = isEnabled
                self.provenanceRawValue = provenanceRawValue
                self.evidenceJSON = evidenceJSON
                self.isSuppressed = isSuppressed
                self.createdAt = createdAt
                self.updatedAt = updatedAt
            }
        }

    // MARK: CategoryCandidateRecord (from Sources/Account/AccountModels.swift)
    final class CategoryCandidateRecord {
            @Attribute(.unique) var id: UUID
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

            init(
                id: UUID,
                transactionKindRawValue: String,
                amountCanonical: String,
                currencyCode: String,
                dateISO: String,
                descriptionText: String,
                accountID: UUID?,
                sourceContextJSON: String?,
                committedTransactionID: UUID?,
                createdAt: Date,
                updatedAt: Date
            ) {
                self.id = id
                self.transactionKindRawValue = transactionKindRawValue
                self.amountCanonical = amountCanonical
                self.currencyCode = currencyCode
                self.dateISO = dateISO
                self.descriptionText = descriptionText
                self.accountID = accountID
                self.sourceContextJSON = sourceContextJSON
                self.committedTransactionID = committedTransactionID
                self.createdAt = createdAt
                self.updatedAt = updatedAt
            }
        }

    // MARK: CategorySuggestionRecord (from Sources/Account/AccountModels.swift)
    final class CategorySuggestionRecord {
            @Attribute(.unique) var id: UUID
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

            init(
                id: UUID,
                candidateID: UUID,
                proposedCategoryID: UUID?,
                proposedNewCategoryName: String?,
                evidenceJSON: String?,
                confidenceBandRawValue: String,
                statusRawValue: String,
                operationID: UUID,
                committedTransactionID: UUID?,
                outcomeErrorText: String?,
                createdAt: Date,
                updatedAt: Date
            ) {
                self.id = id
                self.candidateID = candidateID
                self.proposedCategoryID = proposedCategoryID
                self.proposedNewCategoryName = proposedNewCategoryName
                self.evidenceJSON = evidenceJSON
                self.confidenceBandRawValue = confidenceBandRawValue
                self.statusRawValue = statusRawValue
                self.operationID = operationID
                self.committedTransactionID = committedTransactionID
                self.outcomeErrorText = outcomeErrorText
                self.createdAt = createdAt
                self.updatedAt = updatedAt
            }
        }

    // MARK: Frozen at version 13
    //
    // V13 shipped: v0.2.1376 carries it, so a build on the owner's phone has written a V13 store.
    // #89 adds a field to `CompletedAccountSnapshotRecord`, and adding it to the live class while
    // V13 still pointed at the live class would change the model set of a version already in the
    // wild — the v0.2.1139 failure exactly. So the one record V14 changes is frozen here in its V13
    // shape, and V13's list above resolves `CompletedAccountSnapshotRecord` to this copy rather than
    // to the live class. Nothing else in V13's set changed, so nothing else is copied.

    @Model
    final class CompletedAccountSnapshotRecord {
        @Attribute(.unique) var id: UUID
        var calendarIdentity: String
        var periodLineageKey: String
        @Attribute(.unique) var versionKey: String
        var periodStartDateISO: String
        var periodEndDateISO: String
        var versionNumber: Int
        var parentSnapshotID: UUID?
        var completedAt: Date
        var sourceWorkingAccountID: UUID
        var snapshotFormatVersion: Int
        var totalSummaryCanonicalJSON: String?

        init(
            id: UUID = UUID(),
            calendarIdentity: String = "primary",
            periodStartDateISO: String,
            periodEndDateISO: String,
            versionNumber: Int,
            parentSnapshotID: UUID? = nil,
            completedAt: Date = .now,
            sourceWorkingAccountID: UUID,
            snapshotFormatVersion: Int = 1,
            totalSummaryCanonicalJSON: String? = nil
        ) {
            self.id = id
            self.calendarIdentity = calendarIdentity
            self.periodStartDateISO = periodStartDateISO
            self.periodEndDateISO = periodEndDateISO
            let lineageKey = WorkingAccountRecord.makePeriodLineageKey(
                calendarIdentity: calendarIdentity,
                startDateISO: periodStartDateISO,
                endDateISO: periodEndDateISO
            )
            self.periodLineageKey = lineageKey
            self.versionNumber = versionNumber
            self.versionKey = "\(lineageKey)|v\(versionNumber)"
            self.parentSnapshotID = parentSnapshotID
            self.completedAt = completedAt
            self.sourceWorkingAccountID = sourceWorkingAccountID
            self.snapshotFormatVersion = snapshotFormatVersion
            self.totalSummaryCanonicalJSON = totalSummaryCanonicalJSON
        }
    }

    // MARK: FinancialCategoryRecord (from Sources/Account/FinancialCategoryModels.swift, frozen at
    // version 13)
    //
    // V13 is where a category gained its colour token, symbol and summary, so it holds this copy: a
    // store written by a V13 build records that shape, and V14's fields must not change it.

    @Model
    final class FinancialCategoryRecord {
        @Attribute(.unique) var id: UUID
        var name: String
        var kindRawValue: String
        var expenseNatureRawValue: String?
        var canonicalKey: String?
        var isArchived: Bool
        var sortOrder: Int
        var colorTokenRawValue: String?
        var symbolName: String?
        var summary: String?
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID,
            name: String,
            kindRawValue: String,
            expenseNatureRawValue: String?,
            canonicalKey: String?,
            isArchived: Bool,
            sortOrder: Int,
            colorTokenRawValue: String?,
            symbolName: String?,
            summary: String?,
            createdAt: Date,
            updatedAt: Date
        ) {
            self.id = id
            self.name = name
            self.kindRawValue = kindRawValue
            self.expenseNatureRawValue = expenseNatureRawValue
            self.canonicalKey = canonicalKey
            self.isArchived = isArchived
            self.sortOrder = sortOrder
            self.colorTokenRawValue = colorTokenRawValue
            self.symbolName = symbolName
            self.summary = summary
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }
}

/// #89 (FIN-14) storage half: the totals a completed period was closed with, frozen onto the period
/// itself so a later month's numbers cannot change what an earlier one said.
///
/// V14 adds six defaulted fields to `CompletedAccountSnapshotRecord` and nothing else, so the stage is
/// lightweight. The version is still new because V13 shipped: a V13 store was written against the shape
/// the record had before these fields.
enum AccountSchemaV14: VersionedSchema {
    static let versionIdentifier = Schema.Version(14, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            CategoryRecord.self,
            CommitmentRecord.self,
            CommitmentPauseIntervalRecord.self,
            WorkingAccountRecord.self,
            WorkingAccountEntryRecord.self,
            CompletedAccountSnapshotRecord.self,
            CompletedAccountEntrySnapshotRecord.self,
            AmendmentEventRecord.self,
            FinancialCategoryRecord.self,
            IncomeSourceRecord.self,
            ExpectedIncomeEventRecord.self,
            TransactionRecord.self,
            BudgetRecord.self,
            BudgetAllocationRecord.self,
            TransactionAmendmentRecord.self,
            FinancialAccountRecord.self,
            ReviewExplanationRecord.self,
            CompletedReviewRecord.self,
            SavingsGoalRecord.self,
            RolloverEventRecord.self,
            RolloverRuleRecord.self,
            ImportBatchRecord.self,
            CategoryRuleRecord.self,
            CategoryCandidateRecord.self,
            CategorySuggestionRecord.self
        ]
    }
}

/// The schema every container opens, and the only name call sites use. A later Stage 6 record set
/// moves this alias forward instead of renaming call sites again.
///
/// This stays at the newest version, which is fourteen: the frozen copies exist so an older store can
/// climb to the version the app builds today, never so the app can open at an older one. Rolling it
/// back would leave a store written by today's build unable to open at all.
typealias AccountCurrentSchema = AccountSchemaV14

enum AccountMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [
            AccountSchemaV1.self, AccountSchemaV2.self, AccountSchemaV3.self,
            AccountSchemaV4.self, AccountSchemaV5.self, AccountSchemaV6.self, AccountSchemaV7.self,
            AccountSchemaV8.self, AccountSchemaV9.self, AccountSchemaV10.self, AccountSchemaV11.self,
            AccountSchemaV12.self, AccountSchemaV13.self, AccountSchemaV14.self
        ]
    }

    static var stages: [MigrationStage] {
        [
            migrateV1toV2, migrateV2toV3, migrateV3toV4, migrateV4toV5, migrateV5toV6, migrateV6toV7,
            migrateV7toV8, migrateV8toV9, migrateV9toV10, migrateV10toV11, migrateV11toV12,
            migrateV12toV13, migrateV13toV14
        ]
    }

    /// Lightweight for the same reason as V1 to V2: V3 only adds record types.
    static let migrateV2toV3 = MigrationStage.lightweight(
        fromVersion: AccountSchemaV2.self,
        toVersion: AccountSchemaV3.self
    )

    /// Lightweight for the same reason again: V4 only adds record types.
    static let migrateV3toV4 = MigrationStage.lightweight(
        fromVersion: AccountSchemaV3.self,
        toVersion: AccountSchemaV4.self
    )

    /// Lightweight again: V5 adds the amendment record and nothing that exists changes shape apart
    /// from one defaulted field on `TransactionRecord`.
    static let migrateV4toV5 = MigrationStage.lightweight(
        fromVersion: AccountSchemaV4.self,
        toVersion: AccountSchemaV5.self
    )

    /// Lightweight again: V6 adds the financial account record and one defaulted field on
    /// `TransactionRecord`. This is the stage that carries a store written at the version v0.2.594
    /// shipped all the way to the schema the app builds today.
    static let migrateV5toV6 = MigrationStage.lightweight(
        fromVersion: AccountSchemaV5.self,
        toVersion: AccountSchemaV6.self
    )

    /// Lightweight again: V7 adds two record types and changes nothing that exists. A store written by
    /// the v0.2.708 build climbs from the frozen V6 to V7 with every existing record intact.
    static let migrateV6toV7 = MigrationStage.lightweight(
        fromVersion: AccountSchemaV6.self,
        toVersion: AccountSchemaV7.self
    )

    /// Lightweight again: V8 adds the savings goal record and changes nothing that exists. A store
    /// written by the v0.2.709 build climbs from the frozen V7 to V8 with every existing record
    /// intact.
    static let migrateV7toV8 = MigrationStage.lightweight(
        fromVersion: AccountSchemaV7.self,
        toVersion: AccountSchemaV8.self
    )

    /// Lightweight again: V9 adds the rollover event record and changes nothing that exists. A store
    /// written by the build that shipped V8 climbs from the frozen V8 to V9 with every existing
    /// record intact.
    static let migrateV8toV9 = MigrationStage.lightweight(
        fromVersion: AccountSchemaV8.self,
        toVersion: AccountSchemaV9.self
    )

    /// Lightweight again: V10 adds the rollover rule record and changes nothing that exists. A store
    /// written by a build that carried V9 climbs from the frozen V9 to V10 with every existing record,
    /// rollover events included, intact.
    static let migrateV9toV10 = MigrationStage.lightweight(
        fromVersion: AccountSchemaV9.self,
        toVersion: AccountSchemaV10.self
    )

    /// Lightweight because V11 adds one record type and three defaulted fields on a movement: no
    /// existing value changes shape, and nothing has to be read or rewritten to climb.
    static let migrateV10toV11 = MigrationStage.lightweight(
        fromVersion: AccountSchemaV10.self,
        toVersion: AccountSchemaV11.self
    )
    /// Lightweight for the same reason as the earlier record-set stages: V12 only adds record types,
    /// and the category metadata fields are defaulted, so no custom step is needed.
    static let migrateV11toV12 = MigrationStage.lightweight(
        fromVersion: AccountSchemaV11.self,
        toVersion: AccountSchemaV12.self
    )

    /// Lightweight for the same reason as V1 to V2: V13 adds three defaulted fields to one record and
    /// no record types, so the store climbs without a custom stage. The version is still new, because
    /// V12 shipped and a shipped version's model set must not change under it.
    static let migrateV12toV13 = MigrationStage.lightweight(
        fromVersion: AccountSchemaV12.self,
        toVersion: AccountSchemaV13.self
    )

    /// Lightweight: V14 adds six defaulted totals to the completed snapshot and no record type.
    static let migrateV13toV14 = MigrationStage.lightweight(
        fromVersion: AccountSchemaV13.self,
        toVersion: AccountSchemaV14.self
    )


    /// Lightweight because V2 only adds a record type. A store written at 1.0.0 opens at 2.0.0 with
    /// every existing record intact; the new record starts empty and the defaults are seeded after
    /// the store opens.
    static let migrateV1toV2 = MigrationStage.lightweight(
        fromVersion: AccountSchemaV1.self,
        toVersion: AccountSchemaV2.self
    )
}
