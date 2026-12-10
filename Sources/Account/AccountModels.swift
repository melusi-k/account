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

enum AccountSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            CategoryRecord.self,
            CommitmentRecord.self,
            CommitmentPauseIntervalRecord.self,
            WorkingAccountRecord.self,
            WorkingAccountEntryRecord.self,
            CompletedAccountSnapshotRecord.self,
            CompletedAccountEntrySnapshotRecord.self,
            AmendmentEventRecord.self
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
            CategoryRecord.self,
            CommitmentRecord.self,
            CommitmentPauseIntervalRecord.self,
            WorkingAccountRecord.self,
            WorkingAccountEntryRecord.self,
            CompletedAccountSnapshotRecord.self,
            CompletedAccountEntrySnapshotRecord.self,
            AmendmentEventRecord.self,
            FinancialCategoryRecord.self
        ]
    }
}

/// Version 3 adds the FIN-03 income records: income sources, their expected events, and the
/// transaction record that carries a receipt (FIN-02 sections 5.1, 5.2 and 5.7). Additive again.
///
/// The transaction record is frozen here rather than taken from the live class. A version's schema
/// hash is computed from the entities it lists, so a version that lists the live class silently
/// changes its hash every time that class gains a field: a store written by the build that shipped
/// version 3 then matches nothing in the plan and cannot open. v0.2.594 is that build, and this is
/// the shape it wrote.
enum AccountSchemaV3: VersionedSchema {
    static let versionIdentifier = Schema.Version(3, 0, 0)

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
            TransactionRecord.self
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
        AccountSchemaV3.models + [BudgetRecord.self, BudgetAllocationRecord.self]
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
            TransactionAmendmentRecord.self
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
/// which is what lets a transfer be a linked pair instead of a single one-sided movement. Additive,
/// so the stage is lightweight again. FIN-19's transfer direction rides this stage as a defaulted
/// field on `TransactionRecord`, for the same reason FIN-07's description did.
///
/// This is the current version, so it lists the live classes: a fresh install gets the schema the
/// app builds today, and freezing begins only when a later version replaces this one.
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
}

/// The schema every container opens, and the only name call sites use. A later Stage 6 record set
/// moves this alias forward instead of renaming call sites again.
///
/// This stays at the newest version, which is six: the frozen copies exist so an older store can
/// climb to the version the app builds today, never so the app can open at an older one. Rolling it
/// back would leave a store written by today's build unable to open at all.
typealias AccountCurrentSchema = AccountSchemaV6

enum AccountMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [
            AccountSchemaV1.self, AccountSchemaV2.self, AccountSchemaV3.self,
            AccountSchemaV4.self, AccountSchemaV5.self, AccountSchemaV6.self
        ]
    }

    static var stages: [MigrationStage] {
        [migrateV1toV2, migrateV2toV3, migrateV3toV4, migrateV4toV5, migrateV5toV6]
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

    /// Lightweight because V2 only adds a record type. A store written at 1.0.0 opens at 2.0.0 with
    /// every existing record intact; the new record starts empty and the defaults are seeded after
    /// the store opens.
    static let migrateV1toV2 = MigrationStage.lightweight(
        fromVersion: AccountSchemaV1.self,
        toVersion: AccountSchemaV2.self
    )
}
