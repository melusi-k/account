import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-03's archive side: income sources, expected events and receipts travel in the same backup
/// as everything else (FIN-02 section 9.5), keep their references intact, and a backup written
/// before they existed still restores without disturbing them.
@MainActor
struct IncomeArchiveTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

    // MARK: Fixtures

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container.mainContext
    }

    private func makeDefaults() throws -> (UserDefaults, () -> Void) {
        let suite = "fin03-archive-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    private func exported(_ context: ModelContext, defaults: UserDefaults) throws -> ArchivePayload {
        try ArchiveExporter.export(from: context, defaults: defaults, appVersion: "test", now: t0)
    }

    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func amount(_ value: String, _ currencyCode: String = "ZAR") throws -> DecimalAmount {
        try DecimalAmount(value: value, currencyCode: currencyCode)
    }

    /// One source, one expectation against it, one receipt, plus a once-off expectation.
    private func seedIncome(_ context: ModelContext) throws -> (IncomeSourceRecord, ExpectedIncomeEventRecord, TransactionRecord) {
        let source = try IncomeManagement.createSource(
            name: "Salary",
            expectedAmount: try amount("5000.00"),
            frequency: .monthly,
            nextExpectedDate: try date("2026-02-05"),
            in: context
        )
        let expected = try IncomeManagement.createEvent(
            sourceID: source.id,
            expectedDate: try date("2026-01-05"),
            amount: nil,
            note: "January salary",
            accountingDay: 1,
            in: context
        )
        let received = try IncomeManagement.recordReceipt(
            expectedEventID: expected.id,
            amount: try amount("4800.00"),
            date: try date("2026-01-06"),
            note: nil,
            accountingDay: 1,
            in: context
        )
        _ = try IncomeManagement.createEvent(
            sourceID: nil,
            expectedDate: try date("2026-01-20"),
            amount: try amount("1200.00"),
            note: "Once-off",
            accountingDay: 1,
            in: context
        )
        return (source, expected, received)
    }

    // MARK: Export and codec

    @Test func exportCarriesIncomeRecordsAndTheirReferences() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (source, expected, received) = try seedIncome(context)

        let payload = try exported(context, defaults: defaults)
        let sources = try #require(payload.incomeSources)
        let events = try #require(payload.expectedIncomeEvents)
        let transactions = try #require(payload.transactions)

        #expect(sources.map(\.id) == [source.id])
        #expect(events.count == 2)
        #expect(transactions.map(\.id) == [received.id])
        #expect(transactions.first?.linkedExpectedEventID == expected.id)
        #expect(transactions.first?.kindRawValue == TransactionKind.income.rawValue)
        #expect(events.contains { $0.id == expected.id && $0.sourceID == source.id && $0.periodStartISO == "2026-01-01" })
        #expect(events.contains { $0.sourceID == nil && $0.expectedAmountCanonical == "1200" })

        #expect(payload.counts.incomeSources == 1)
        #expect(payload.counts.expectedIncomeEvents == 2)
        #expect(payload.counts.transactions == 1)

        let decoded = try ArchiveCodec.decode(try ArchiveCodec.encode(payload))
        #expect(decoded.incomeSources?.map(\.id) == sources.map(\.id))
        #expect(decoded.expectedIncomeEvents?.count == 2)
        #expect(decoded.transactions?.first?.linkedExpectedEventID == expected.id)
        #expect(ArchiveCodec.currentFormatVersion == 11)
    }

    @Test func aTransactionPointingAtAMissingExpectationIsRejected() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        _ = try seedIncome(context)

        var payload = try exported(context, defaults: defaults)
        payload.transactions?[0].linkedExpectedEventID = UUID()

        let problems = ArchiveCodec.validate(payload)
        #expect(problems.contains { $0.contains("points at a missing expected income event") })
        #expect(throws: ArchiveError.self) {
            _ = try ArchiveCodec.decode(try ArchiveCodec.encode(payload))
        }
    }

    @Test func anUnknownFrequencyOrKindIsRejected() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        _ = try seedIncome(context)

        var payload = try exported(context, defaults: defaults)
        payload.incomeSources?[0].frequencyRawValue = "sometimes"
        #expect(ArchiveCodec.validate(payload).contains { $0.contains("unknown frequency") })

        payload = try exported(context, defaults: defaults)
        payload.transactions?[0].kindRawValue = "donation"
        #expect(ArchiveCodec.validate(payload).contains { $0.contains("unknown kind") })
    }

    // MARK: Replace

    @Test func replaceMakesTheIncomeRecordsMatchTheArchive() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (keptSource, keptEvent, keptReceipt) = try seedIncome(source)
        let payload = try exported(source, defaults: defaults)

        let target = try makeContext()
        let localOnly = try IncomeManagement.createSource(
            name: "Local only",
            expectedAmount: try amount("100.00"),
            frequency: .monthly,
            nextExpectedDate: nil,
            in: target
        )
        _ = try IncomeManagement.recordUnlinkedReceipt(
            amount: try amount("50.00"),
            date: try date("2026-01-09"),
            note: nil,
            accountingDay: 1,
            in: target
        )
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        _ = try ArchiveImporter.replace(payload, into: target, defaults: targetDefaults)

        let sources = try target.fetch(FetchDescriptor<IncomeSourceRecord>())
        #expect(sources.map(\.id) == [keptSource.id])
        #expect(!sources.contains { $0.id == localOnly.id })
        let events = try target.fetch(FetchDescriptor<ExpectedIncomeEventRecord>())
        #expect(Set(events.map(\.id)).count == 2)
        #expect(events.contains { $0.id == keptEvent.id && $0.sourceID == keptSource.id })
        let transactions = try target.fetch(FetchDescriptor<TransactionRecord>())
        #expect(transactions.map(\.id) == [keptReceipt.id])
        #expect(transactions.first?.linkedExpectedEventID == keptEvent.id)
    }

    @Test func aBackupFromBeforeIncomeExistedLeavesIncomeInPlace() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        _ = try seedIncome(source)
        var payload = try exported(source, defaults: defaults)
        // What a format 2 file looks like: it carries no opinion about income.
        payload.incomeSources = nil
        payload.expectedIncomeEvents = nil
        payload.transactions = nil

        let target = try makeContext()
        let local = try IncomeManagement.createSource(
            name: "Local only",
            expectedAmount: try amount("100.00"),
            frequency: .monthly,
            nextExpectedDate: nil,
            in: target
        )
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        _ = try ArchiveImporter.replace(payload, into: target, defaults: targetDefaults)

        let sources = try target.fetch(FetchDescriptor<IncomeSourceRecord>())
        #expect(sources.map(\.id) == [local.id])
    }

    // MARK: Merge

    @Test func mergeAddsWhatIsMissingAndLeavesTheRestAlone() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (keptSource, _, keptReceipt) = try seedIncome(source)
        let payload = try exported(source, defaults: defaults)

        let target = try makeContext()
        // The target already holds the same source by id: merging it again changes nothing.
        target.insert(IncomeSourceRecord(
            id: keptSource.id,
            name: "Salary",
            expectedAmountCanonical: "5000",
            expectedCurrencyCode: "ZAR",
            frequencyRawValue: IncomeFrequency.monthly.rawValue,
            nextExpectedDateISO: "2026-02-05",
            createdAt: t0,
            updatedAt: t0
        ))
        try target.save()
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        _ = try ArchiveImporter.merge(payload, into: target, defaults: targetDefaults)

        #expect(try target.fetch(FetchDescriptor<IncomeSourceRecord>()).count == 1)
        #expect(try target.fetch(FetchDescriptor<ExpectedIncomeEventRecord>()).count == 2)
        #expect(try target.fetch(FetchDescriptor<TransactionRecord>()).map(\.id) == [keptReceipt.id])
    }
}
