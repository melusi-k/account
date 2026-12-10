import SwiftData
import Testing
@testable import Account

/// The schema version, the schema list and the stage list, asserted in one place so that a stage's
/// bump edits this file instead of every test that happens to mention a version.
///
/// A version is added when the record set changes, not when a field is added. Every version in this
/// plan lists the live model types, so two versions with the same record set compute the same schema
/// checksum, and SwiftData refuses a migration plan whose stages share a checksum. A field with a
/// default is an implicit lightweight migration inside the current version instead, which is why
/// FIN-07 added none.
enum SchemaExpectations {
    /// Every version the plan knows, oldest first. Adding a version means adding it here and to
    /// `AccountMigrationPlan.schemas` and `AccountMigrationPlan.stages`.
    static let recordSets: [any VersionedSchema.Type] = [
        AccountSchemaV1.self,
        AccountSchemaV2.self,
        AccountSchemaV3.self,
        AccountSchemaV4.self,
        AccountSchemaV5.self
    ]

    /// The version every container opens.
    static let currentVersionIdentifier = Schema.Version(5, 0, 0)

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
    }
}
