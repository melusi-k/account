import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-19's archive side: accounts and transfers travel in the same backup as everything else, and a
/// file that carries half a transfer is refused rather than restored into a register that cannot
/// balance it (FIN-02 sections 6.1 and 9.5). Format 6 is the version that knows about both.
@MainActor
struct FinancialAccountArchiveTests {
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
        let suite = "fin19-archive-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func amount(_ value: String, _ currencyCode: String = "ZAR") throws -> DecimalAmount {
        try DecimalAmount(value: value, currencyCode: currencyCode)
    }

    private func exported(_ context: ModelContext, defaults: UserDefaults) throws -> ArchivePayload {
        try ArchiveExporter.export(from: context, defaults: defaults, appVersion: "test", now: t0)
    }

    @discardableResult
    private func account(
        _ context: ModelContext,
        name: String,
        currency: String = "ZAR",
        opening: String? = nil,
        archived: Bool = false
    ) throws -> FinancialAccountRecord {
        let record = try FinancialAccountManagement.create(
            name: name,
            kind: .bank,
            currencyCode: currency,
            openingBalance: try opening.map { try amount($0, currency) },
            openingBalanceDate: opening == nil ? nil : try date("2026-01-01"),
            in: context,
            now: t0
        )
        if archived {
            try FinancialAccountManagement.archive(id: record.id, in: context, now: t0)
        }
        return record
    }

    /// Two accounts, a cross-currency transfer between them, and one plain expense, so the payload
    /// carries an account reference, a transfer pair and the evidence that pair implies.
    private func seedAccounts(_ context: ModelContext) throws -> (FinancialAccountRecord, FinancialAccountRecord) {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        let dollars = try account(context, name: "Dollars", currency: "USD", opening: "500")
        let rand = try account(context, name: "Rand", opening: "0", archived: true)

        var transfer = TransferDraft()
        transfer.fromAccountID = dollars.id
        transfer.toAccountID = rand.id
        transfer.amount = try amount("100", "USD")
        transfer.receivedAmount = try amount("1800", "ZAR")
        transfer.date = try date("2026-01-15")
        transfer.descriptionText = "Bring dollars home"
        // The destination account is archived, so the transfer is recorded while both are open and
        // the account is archived afterwards, which is how a real archive happens.
        try FinancialAccountManagement.restore(id: rand.id, in: context, now: t0)
        try TransactionManagement.recordTransfer(transfer, accountingDay: 1, in: context, now: t0)
        try FinancialAccountManagement.archive(id: rand.id, in: context, now: t0)
        return (dollars, rand)
    }

    // MARK: Format

    @Test func theFormatKnowsAboutAccounts() throws {
        #expect(ArchiveCodec.currentFormatVersion == 11)
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        _ = try seedAccounts(context)

        let payload = try exported(context, defaults: defaults)
        #expect(payload.financialAccounts?.count == 2)
        #expect(payload.financialAccounts?.allSatisfy { $0.kindRawValue == FinancialAccountKind.bank.rawValue } == true)
        #expect(ArchiveCodec.validate(payload).isEmpty)
    }

    // MARK: AC-5: the backup carries the accounts and the transfers

    @Test func accountsAndTransfersSurviveARestore() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (dollars, rand) = try seedAccounts(source)
        let payload = try exported(source, defaults: defaults)

        let target = try makeContext()
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }
        _ = try ArchiveImporter.replace(payload, into: target, defaults: targetDefaults)

        let restoredDollars = try #require(try FinancialAccountManagement.account(id: dollars.id, in: target))
        #expect(restoredDollars.name == "Dollars")
        #expect(restoredDollars.currencyCode == "USD")
        #expect(restoredDollars.openingBalanceCanonical == "500")
        #expect(restoredDollars.openingBalanceDateISO == "2026-01-01")
        #expect(restoredDollars.isArchived == false)

        let restoredRand = try #require(try FinancialAccountManagement.account(id: rand.id, in: target))
        #expect(restoredRand.isArchived)

        let rows = try target.fetch(FetchDescriptor<TransactionRecord>())
        #expect(rows.count == 2)
        let debit = try #require(rows.first { $0.transferDirection == .debit })
        let credit = try #require(rows.first { $0.transferDirection == .credit })
        #expect(debit.accountID == dollars.id)
        #expect(credit.accountID == rand.id)
        #expect(debit.currencyCode == "USD")
        #expect(credit.currencyCode == "ZAR")
        #expect(debit.linkedTransactionID == credit.id)
        #expect(credit.linkedTransactionID == debit.id)
        let evidence = try #require(TransactionManagement.transferEvidence(of: credit))
        #expect(evidence.impliedRate == "18")
        #expect(evidence.origin == "userEntered")
        #expect(try FinancialAccountManagement.balance(id: dollars.id, in: target).calculated == 400)
        #expect(try FinancialAccountManagement.balance(id: rand.id, in: target).calculated == 1800)
    }

    @Test func aBackupFromBeforeAccountsExistedLeavesThemAlone() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        _ = try seedAccounts(source)
        var payload = try exported(source, defaults: defaults)
        // A format 5 file carries no opinion about accounts, and its movements have no account to
        // point at either: accounts did not exist when it was written.
        payload.financialAccounts = nil
        if var rows = payload.transactions {
            for index in rows.indices {
                rows[index].accountID = nil
            }
            payload.transactions = rows
        }

        let target = try makeContext()
        let local = try account(target, name: "Local wallet", opening: "250")
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        _ = try ArchiveImporter.replace(payload, into: target, defaults: targetDefaults)

        #expect(try FinancialAccountManagement.accounts(in: target).map(\.id) == [local.id])
        let rows = try target.fetch(FetchDescriptor<TransactionRecord>())
        #expect(rows.count == 2)
        #expect(rows.allSatisfy { $0.accountID == nil })
        // The transfer pair still points at itself, so it restores as one movement.
        let debit = try #require(rows.first { $0.transferDirection == .debit })
        let credit = try #require(rows.first { $0.transferDirection == .credit })
        #expect(debit.linkedTransactionID == credit.id)
        #expect(TransactionManagement.transferEvidence(of: debit)?.impliedRate == "18")
    }

    @Test func mergingTwiceLeavesOneSetOfAccounts() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (dollars, _) = try seedAccounts(source)
        let payload = try exported(source, defaults: defaults)

        let target = try makeContext()
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }
        _ = try ArchiveImporter.merge(payload, into: target, defaults: targetDefaults)
        _ = try ArchiveImporter.merge(payload, into: target, defaults: targetDefaults)

        #expect(try FinancialAccountManagement.accounts(in: target).count == 2)
        #expect(try target.fetch(FetchDescriptor<TransactionRecord>()).count == 2)
        #expect(try FinancialAccountManagement.balance(id: dollars.id, in: target).calculated == 400)
    }

    // MARK: A pair is either whole or refused

    @Test func halfATransferIsRefused() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        _ = try seedAccounts(context)
        var payload = try exported(context, defaults: defaults)
        let credit = try #require(payload.transactions?.first { $0.transferDirectionRawValue == TransferDirection.credit.rawValue })
        payload.transactions?.removeAll { $0.id == credit.id }

        let problems = ArchiveCodec.validate(payload)
        #expect(problems.contains { $0.contains("missing transaction") })
        #expect(problems.contains { $0.contains("no counterpart") })

        let data = try ArchiveCodec.encode(payload)
        #expect(throws: ArchiveError.integrity(problems)) {
            _ = try ArchiveCodec.decode(data)
        }
    }

    @Test func aTransferWithNoDirectionIsRefused() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        _ = try seedAccounts(context)
        var payload = try exported(context, defaults: defaults)
        var rows = try #require(payload.transactions)
        let index = try #require(rows.firstIndex { $0.transferDirectionRawValue == TransferDirection.debit.rawValue })
        rows[index].transferDirectionRawValue = nil
        payload.transactions = rows

        #expect(ArchiveCodec.validate(payload).contains { $0.contains("has no direction") })
    }

    @Test func aDirectionOnSomethingThatIsNotATransferIsRefused() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let wallet = try account(context, name: "Wallet", opening: "100")
        // An expense carries a category, so the fixture supplies one: without it the movement is
        // refused for the category and the test would be proving the wrong refusal.
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        let groceries = try #require(
            try FinancialCategoryManagement.category(matchingImportedLabel: "Groceries", in: context)
        )
        var expense = TransactionDraft()
        expense.kind = .expense
        expense.amount = try amount("50")
        expense.date = try date("2026-01-10")
        expense.descriptionText = "Coffee"
        expense.categoryID = groceries.id
        expense.accountID = wallet.id
        let record = try TransactionManagement.create(expense, accountingDay: 1, in: context)

        var payload = try exported(context, defaults: defaults)
        var rows = try #require(payload.transactions)
        let index = try #require(rows.firstIndex { $0.id == record.id })
        rows[index].transferDirectionRawValue = TransferDirection.debit.rawValue
        payload.transactions = rows

        #expect(ArchiveCodec.validate(payload).contains { $0.contains("is not a transfer") })
    }

    @Test func aMovementThatPointsAtAMissingAccountIsRefused() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        _ = try seedAccounts(context)
        var payload = try exported(context, defaults: defaults)
        payload.financialAccounts = []

        #expect(ArchiveCodec.validate(payload).contains { $0.contains("missing financial account") })
    }

    @Test func aPairThatPointsAtSomethingOtherThanATransferIsRefused() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        _ = try seedAccounts(context)
        var payload = try exported(context, defaults: defaults)
        var rows = try #require(payload.transactions)
        let debitIndex = try #require(rows.firstIndex { $0.transferDirectionRawValue == TransferDirection.debit.rawValue })
        let creditIndex = try #require(rows.firstIndex { $0.transferDirectionRawValue == TransferDirection.credit.rawValue })
        rows[creditIndex].kindRawValue = TransactionKind.expense.rawValue
        rows[creditIndex].transferDirectionRawValue = nil
        payload.transactions = rows
        _ = debitIndex

        #expect(ArchiveCodec.validate(payload).contains { $0.contains("points at a transaction that is not a transfer") })
    }
}
