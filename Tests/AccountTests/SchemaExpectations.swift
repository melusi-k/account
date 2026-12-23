import SwiftData
import Testing
@testable import Account

/// The schema version, the schema list and the stage list, asserted in one place so that a stage's
/// bump edits this file instead of every test that happens to mention a version.
///
/// A version is added whenever the shape of a shipped version would otherwise change, and that
/// includes a field added to a live model a shipped version still points at. Two versions that listed
/// the same record set would compute the same schema checksum, and SwiftData refuses a migration plan
/// whose stages share a checksum; the shipped versions each list their own frozen record types and the
/// current one lists the live types, so no two of them share a record set.
///
/// A defaulted field is an implicit lightweight migration inside the version that adds it, which is
/// why the stage itself needs no custom code. That says nothing about the version number: a field added
/// under a version that already shipped still needs a new version, because the shipped build's store
/// was written against the old shape and the plan recognises it by that shape. V13 exists for exactly
/// that reason: three defaulted fields on `FinancialCategoryRecord`, no new record type.
///
/// Nothing here is a literal count. The version count and the stage count are read off `recordSets`,
/// so the next stage adds one line to the list and edits nothing else in this file or in any test that
/// calls `expectTheCurrentSchema()`.
enum SchemaExpectations {
    /// Every version the plan knows, oldest first. Adding a version means adding it here; the plan's
    /// `schemas` and `stages` are asserted against this list below.
    static let recordSets: [any VersionedSchema.Type] = [
        AccountSchemaV1.self,
        AccountSchemaV2.self,
        AccountSchemaV3.self,
        AccountSchemaV4.self,
        AccountSchemaV5.self,
        AccountSchemaV6.self,
        AccountSchemaV7.self,
        AccountSchemaV8.self,
        AccountSchemaV9.self,
        AccountSchemaV10.self,
        AccountSchemaV11.self,
        AccountSchemaV12.self,
        AccountSchemaV13.self,
        AccountSchemaV14.self
    ]

    /// The version every container opens.
    static let currentVersionIdentifier = Schema.Version(14, 0, 0)

    static var schemaCount: Int { recordSets.count }
    static var stageCount: Int { recordSets.count - 1 }

    /// Every version a shipped build carried must list frozen copies, never the live model types.
    ///
    /// This is not style. A shipped store records the model set of the version that wrote it, and
    /// SwiftData recognises that store by matching that set against the plan. A version that points at
    /// a live class changes shape the moment the class gains a field, so the plan stops recognising the
    /// stores it wrote: that is exactly how v0.2.1139 failed to open a store written by v0.2.1123, with
    /// "Cannot use staged migration with an unknown model version", after V11 added three defaulted
    /// fields to `TransactionRecord` while V10 still pointed at it. A frozen copy is a nested type
    /// inside the schema enum; a live class reflects as the bare type name.
    static func expectEveryShippedSchemaIsFrozen() {
        let shipped = recordSets.dropLast()
        for schema in shipped {
            for model in schema.models {
                let name = String(reflecting: model)
                #expect(
                    name.contains("AccountSchemaV"),
                    "\(schema.versionIdentifier) lists the live model \(name). A version a shipped build carried must list its own frozen copy, or a field added to the live model changes that version's model set and a store written by the shipped build can no longer be opened."
                )
            }
        }
    }

    /// What every stage's tests assert about the plan: the current version is the newest one listed,
    /// the plan carries exactly those versions in order, and it has one stage per step between them.
    static func expectTheCurrentSchema() {
        #expect(AccountCurrentSchema.versionIdentifier == currentVersionIdentifier)
        #expect(recordSets.last?.versionIdentifier == currentVersionIdentifier)
        #expect(AccountMigrationPlan.schemas.map { $0.versionIdentifier } == recordSets.map { $0.versionIdentifier })
        #expect(AccountMigrationPlan.schemas.count == schemaCount)
        #expect(AccountMigrationPlan.stages.count == stageCount)
        // The list is the whole truth: every version identifier is distinct and increasing, so a
        // duplicated or out-of-order entry cannot slip past the count checks above.
        let identifiers = recordSets.map { $0.versionIdentifier }
        #expect(Set(identifiers).count == identifiers.count)
        #expect(zip(identifiers, identifiers.dropFirst()).allSatisfy { $0 < $1 })
        expectEveryShippedSchemaIsFrozen()
    }
}
