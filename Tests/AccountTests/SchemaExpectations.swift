import SwiftData
import Testing
@testable import Account

/// The schema version, the schema list and the stage list, asserted in one place so that a stage's
/// bump edits this file instead of every test that happens to mention a version.
///
/// A version is added when the record set changes, not when a field is added. Two versions that
/// listed the same record set would compute the same schema checksum, and SwiftData refuses a
/// migration plan whose stages share a checksum; the shipped versions each list their own frozen
/// record types and the current one lists the live types, so no two of them share a record set. A
/// field with a default is an implicit lightweight migration inside the version that adds it, which
/// is why FIN-07's description field added no version of its own, while the FIN-07 amendment record
/// and the FIN-19 account record each did.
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
        AccountSchemaV11.self
    ]

    /// The version every container opens.
    static let currentVersionIdentifier = Schema.Version(11, 0, 0)

    static var schemaCount: Int { recordSets.count }
    static var stageCount: Int { recordSets.count - 1 }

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
    }
}
