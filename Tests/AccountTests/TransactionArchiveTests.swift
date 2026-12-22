import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-07's archive side: the register travels in the same backup as everything else (FIN-02
/// section 9.5), its links survive, and a backup written before a movement had a description still
/// restores without losing the movement. The description is the one field this stage added to the
/// format, so the file version moves to 5 and format 4 files stay readable.
@MainActor
struct TransactionArchiveTests {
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
        let suite = "fin07-archive-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    private func exported(_ context: ModelContext, defaults: UserDefaults) throws -> ArchivePayload {
        try ArchiveExporter.export(from: context, defaults: defaults, appVersion: "test", now: t0)
    }

    /// Changes one movement in a payload the way a hand-edited or older file might differ.
    private func mutate(
        _ payload: inout ArchivePayload,
        transaction id: UUID,
        _ change: (inout ArchiveTransaction) -> Void
    ) throws {
        var rows = try #require(payload.transactions)
        let index = try #require(rows.firstIndex { $0.id == id })
        change(&rows[index])
        payload.transactions = rows
    }

    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func amount(_ value: String, _ currencyCode: String = "ZAR") throws -> DecimalAmount {
        try DecimalAmount(value: value, currencyCode: currencyCode)
    }

    private func period(containing iso8601: String) throws -> AccountingPeriod {
        try AccountingCalendarEngine.period(containing: date(iso8601), accountingDay: 1)
    }

    private func category(_ context: ModelContext, _ label: String) throws -> FinancialCategoryRecord {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return try #require(try FinancialCategoryManagement.category(matchingImportedLabel: label, in: context))
    }

    /// One expense, the refund that offsets it, and the receipt that answers an expectation, so the
    /// archive has to carry a category reference, a transaction-to-transaction link and an
    /// expectation link at once.
    private func seedRegister(_ context: ModelContext) throws -> (TransactionRecord, TransactionRecord, TransactionRecord) {
        let groceries = try category(context, "Groceries")
        let expected = try IncomeManagement.createEvent(
            sourceID: nil,
            expectedDate: try date("2026-01-05"),
            amount: try amount("32000.00"),
            note: nil,
            accountingDay: 1,
            in: context
        )
        let expense = try TransactionManagement.create(
            try draft(amount: "600.00", description: "Winter coat", categoryID: groceries.id, note: "kept the slip"),
            accountingDay: 1,
            in: context
        )
        let refund = try TransactionManagement.create(
            try draft(
                kind: .refund,
                amount: "150.00",
                description: "Coat returned",
                categoryID: groceries.id,
                refundedTransactionID: expense.id
            ),
            accountingDay: 1,
            in: context
        )
        let receipt = try TransactionManagement.create(
            try draft(
                kind: .income,
                amount: "32000.00",
                date: "2026-01-05",
                description: "January salary",
                linkedExpectedEventID: expected.id
            ),
            accountingDay: 1,
            in: context
        )
        return (expense, refund, receipt)
    }

    /// Completes the period's monthly account, which is what makes the period history.
    private func completePeriod(_ period: AccountingPeriod, in context: ModelContext) throws {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let starter = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var commitment = CommitmentDraft()
        commitment.name = "Annual insurance"
        commitment.categoryID = starter.id
        commitment.kind = .onceOff
        commitment.onceOffDueDate = period.startDate
        commitment.amountText = ""
        let validated = try #require(CommitmentDraftValidation.validated(commitment))
        _ = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)

        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(!entries.isEmpty, "the period must have an entry, or completion proves nothing")
        for entry in entries {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        _ = try AccountHistoryStore.complete(accountID: account.id, in: context, now: t0)
        #expect(try IncomeManagement.isCompleted(period, in: context))
    }

    private func draft(
        kind: TransactionKind = .expense,
        amount value: String = "100.00",
        currency: String = "ZAR",
        date iso8601: String = "2026-01-10",
        description text: String = "Groceries",
        categoryID: UUID? = nil,
        note: String = "",
        linkedExpectedEventID: UUID? = nil,
        refundedTransactionID: UUID? = nil
    ) throws -> TransactionDraft {
        var draft = TransactionDraft()
        draft.kind = kind
        draft.amount = try amount(value, currency)
        draft.date = try date(iso8601)
        draft.descriptionText = text
        draft.categoryID = categoryID
        draft.note = note
        draft.linkedExpectedEventID = linkedExpectedEventID
        draft.refundedTransactionID = refundedTransactionID
        return draft
    }

    // MARK: Export and codec

    @Test func exportCarriesTheRegisterAndItsLinks() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (expense, refund, receipt) = try seedRegister(context)

        let payload = try exported(context, defaults: defaults)
        let rows = try #require(payload.transactions)

        #expect(Set(rows.map(\.id)) == Set([expense.id, refund.id, receipt.id]))
        #expect(payload.counts.transactions == 3)

        let expenseRow = try #require(rows.first { $0.id == expense.id })
        #expect(expenseRow.descriptionText == "Winter coat")
        #expect(expenseRow.note == "kept the slip")
        #expect(expenseRow.periodStartISO == "2026-01-01")
        #expect(expenseRow.periodEndISO == "2026-01-31")
        #expect(expenseRow.categoryID == expense.categoryID)

        let refundRow = try #require(rows.first { $0.id == refund.id })
        #expect(refundRow.linkedTransactionID == expense.id)
        let receiptRow = try #require(rows.first { $0.id == receipt.id })
        #expect(receiptRow.linkedExpectedEventID == receipt.linkedExpectedEventID)

        // The file keeps the description through encode and decode: it is part of format 5.
        let decoded = try ArchiveCodec.decode(try ArchiveCodec.encode(payload))
        let decodedRow = try #require(decoded.transactions?.first { $0.id == expense.id })
        #expect(decodedRow.descriptionText == "Winter coat")
        #expect(ArchiveCodec.currentFormatVersion == 10)
    }

    @Test func aMovementWithoutANoteWritesNoNote() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let groceries = try category(context, "Groceries")
        let record = try TransactionManagement.create(
            try draft(amount: "80.00", description: "Parking", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )

        let payload = try exported(context, defaults: defaults)
        let row = try #require(payload.transactions?.first { $0.id == record.id })
        #expect(row.descriptionText == "Parking")
        #expect(row.note == nil, "a movement with no note writes no note")

        // A description is required, so the register cannot store one it does not have.
        #expect(throws: TransactionError.descriptionRequired) {
            try TransactionManagement.update(
                id: record.id,
                with: try draft(amount: "80.00", description: "   ", categoryID: groceries.id),
                accountingDay: 1,
                in: context
            )
        }
    }

    @Test func aRegisterThatDoesNotHoldTogetherIsRejected() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (expense, refund, receipt) = try seedRegister(context)

        var payload = try exported(context, defaults: defaults)
        try mutate(&payload, transaction: refund.id) { $0.linkedTransactionID = UUID() }
        #expect(ArchiveCodec.validate(payload).contains { $0.contains("points at a missing transaction") })

        payload = try exported(context, defaults: defaults)
        try mutate(&payload, transaction: expense.id) { $0.kindRawValue = "gift" }
        #expect(ArchiveCodec.validate(payload).contains { $0.contains("has an unknown kind") })

        payload = try exported(context, defaults: defaults)
        try mutate(&payload, transaction: receipt.id) { $0.linkedExpectedEventID = UUID() }
        #expect(ArchiveCodec.validate(payload).contains { $0.contains("points at a missing expected income event") })

        payload = try exported(context, defaults: defaults)
        let duplicate = try #require(payload.transactions?.first { $0.id == expense.id })
        payload.transactions?.append(duplicate)
        #expect(ArchiveCodec.validate(payload).contains { $0.contains("duplicate transaction id") })

        // A register that does hold together validates clean.
        let good = try exported(context, defaults: defaults)
        #expect(ArchiveCodec.validate(good).isEmpty)
    }

    // MARK: Replace

    @Test func replaceMakesTheRegisterMatchTheArchive() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (expense, refund, receipt) = try seedRegister(source)
        let payload = try exported(source, defaults: defaults)

        let target = try makeContext()
        let groceries = try category(target, "Groceries")
        _ = try TransactionManagement.create(
            try draft(amount: "55.00", description: "Local coffee", categoryID: groceries.id),
            accountingDay: 1,
            in: target
        )
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        _ = try ArchiveImporter.replace(payload, into: target, defaults: targetDefaults)

        let rows = try target.fetch(FetchDescriptor<TransactionRecord>())
        #expect(Set(rows.map(\.id)) == Set([expense.id, refund.id, receipt.id]))
        let restored = try #require(rows.first { $0.id == expense.id })
        #expect(restored.descriptionText == "Winter coat")
        #expect(restored.note == "kept the slip")
        #expect(restored.periodStartISO == "2026-01-01")
        #expect(rows.first { $0.id == refund.id }?.linkedTransactionID == expense.id)
        #expect(try TransactionManagement.actuals(in: period(containing: "2026-01-15"), in: target).expenses["ZAR"] == 450)
    }

    @Test func aBackupFromBeforeMovementsHadDescriptionsStillRestores() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (expense, _, _) = try seedRegister(source)
        var payload = try exported(source, defaults: defaults)
        // What a format 4 file looks like: every movement is there, none of them has a description.
        if var rows = payload.transactions {
            for index in rows.indices {
                rows[index].descriptionText = nil
            }
            payload.transactions = rows
        }

        let target = try makeContext()
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        _ = try ArchiveImporter.merge(payload, into: target, defaults: targetDefaults)

        let restored = try #require(try TransactionManagement.transaction(id: expense.id, in: target))
        #expect(restored.descriptionText.isEmpty)
        #expect(restored.amountCanonical == "600")
        #expect(restored.dateISO == "2026-01-10")
        #expect(restored.categoryID == expense.categoryID)
    }

    @Test func aBackupFromBeforeMovementsExistedLeavesTheRegisterInPlace() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        _ = try seedRegister(source)
        var payload = try exported(source, defaults: defaults)
        // A format 3 file carries no opinion about the register.
        payload.transactions = nil

        let target = try makeContext()
        let groceries = try category(target, "Groceries")
        let local = try TransactionManagement.create(
            try draft(amount: "55.00", description: "Local coffee", categoryID: groceries.id),
            accountingDay: 1,
            in: target
        )
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        _ = try ArchiveImporter.replace(payload, into: target, defaults: targetDefaults)

        let rows = try target.fetch(FetchDescriptor<TransactionRecord>())
        #expect(rows.map(\.id) == [local.id])
        #expect(rows.first?.descriptionText == "Local coffee")
    }

    // MARK: Merge

    @Test func mergeAddsTheRegisterOnceAndIsIdempotent() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (expense, refund, receipt) = try seedRegister(source)
        let payload = try exported(source, defaults: defaults)

        let target = try makeContext()
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        _ = try ArchiveImporter.merge(payload, into: target, defaults: targetDefaults)
        #expect(Set(try target.fetch(FetchDescriptor<TransactionRecord>()).map(\.id)) == Set([expense.id, refund.id, receipt.id]))

        // Merging the same backup again changes nothing and never doubles a movement.
        _ = try ArchiveImporter.merge(payload, into: target, defaults: targetDefaults)
        #expect(try target.fetch(FetchDescriptor<TransactionRecord>()).count == 3)
        #expect(try TransactionManagement.actuals(in: period(containing: "2026-01-15"), in: target).expenses["ZAR"] == 450)
    }
    // MARK: FIN-07 AC-5: the amendment audit travels with the register

    @Test func theAmendmentAuditSurvivesARestore() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (expense, refund, _) = try seedRegister(source)
        let january = try period(containing: "2026-01-15")
        try completePeriod(january, in: source)
        let amendment = try TransactionAmendmentManagement.amend(
            id: refund.id,
            with: try draft(
                kind: .refund,
                amount: "150.00",
                description: "Coat returned, partly worn",
                categoryID: expense.categoryID,
                refundedTransactionID: expense.id
            ),
            reason: "The note did not say why it came back",
            accountingDay: 1,
            in: source,
            now: t0
        )
        let payload = try exported(source, defaults: defaults)
        #expect(payload.transactionAmendments?.count == 1)

        let target = try makeContext()
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }
        _ = try ArchiveImporter.replace(payload, into: target, defaults: targetDefaults)

        let restored = try #require(
            try TransactionAmendmentManagement.amendments(forTransaction: refund.id, in: target).first
        )
        #expect(restored.id == amendment.id)
        #expect(restored.reason == "The note did not say why it came back")
        #expect(restored.kind == .edited)
        #expect(restored.changedFields == ["descriptionText"])
        #expect(restored.beforeJSON?.contains("Coat returned") == true)
        #expect(restored.afterJSON?.contains("Coat returned, partly worn") == true)
        #expect(try TransactionManagement.transaction(id: refund.id, in: target)?.descriptionText == "Coat returned, partly worn")
    }

    @Test func anAuditRowThatPointsAtNothingIsRefusedUnlessItRemovedTheMovement() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (expense, refund, _) = try seedRegister(source)
        let january = try period(containing: "2026-01-15")
        try completePeriod(january, in: source)
        _ = try TransactionAmendmentManagement.amend(
            id: refund.id,
            with: try draft(
                kind: .refund,
                amount: "150.00",
                description: "Coat returned, partly worn",
                categoryID: expense.categoryID,
                refundedTransactionID: expense.id
            ),
            reason: "The note did not say why it came back",
            accountingDay: 1,
            in: source,
            now: t0
        )
        var payload = try exported(source, defaults: defaults)

        // A correction to a movement the file does not contain is a broken audit, so it is refused.
        payload.transactions = payload.transactions?.filter { $0.id != refund.id }
        #expect(ArchiveCodec.validate(payload).contains { $0.contains("transaction amendment") && $0.contains("missing transaction") })

        // A removal is the one kind that legitimately outlives its movement.
        var rows = try #require(payload.transactionAmendments)
        rows[0].kindRawValue = TransactionAmendmentKind.deleted.rawValue
        payload.transactionAmendments = rows
        #expect(!ArchiveCodec.validate(payload).contains { $0.contains("transaction amendment") && $0.contains("missing transaction") })
    }

    @Test func anAuditRowWithoutAReasonIsRefused() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (expense, refund, _) = try seedRegister(source)
        let january = try period(containing: "2026-01-15")
        try completePeriod(january, in: source)
        _ = try TransactionAmendmentManagement.amend(
            id: refund.id,
            with: try draft(
                kind: .refund,
                amount: "150.00",
                description: "Coat returned, partly worn",
                categoryID: expense.categoryID,
                refundedTransactionID: expense.id
            ),
            reason: "The note did not say why it came back",
            accountingDay: 1,
            in: source,
            now: t0
        )
        var payload = try exported(source, defaults: defaults)
        var rows = try #require(payload.transactionAmendments)
        rows[0].reason = "   "
        payload.transactionAmendments = rows

        #expect(ArchiveCodec.validate(payload).contains { $0.contains("has no reason") })
    }

    // MARK: FIN-07 review, finding 2: a file is held to the refund rules the register enforces

    /// `seedRegister`'s payload, with the ids the refund tests need to break one thing at a time.
    private func seededPayload(
        _ context: ModelContext,
        defaults: UserDefaults
    ) throws -> (payload: ArchivePayload, expenseID: UUID, refundID: UUID, receiptID: UUID) {
        let (expense, refund, receipt) = try seedRegister(context)
        return (try exported(context, defaults: defaults), expense.id, refund.id, receipt.id)
    }

    @Test func aRefundThatNamesNoExpenseIsRefused() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let seeded = try seededPayload(context, defaults: defaults)
        var payload = seeded.payload
        try mutate(&payload, transaction: seeded.refundID) { $0.linkedTransactionID = nil }

        let problems = ArchiveCodec.validate(payload)
        #expect(problems.contains { $0.contains("names no expense") })
        let data = try ArchiveCodec.encode(payload)
        #expect(throws: ArchiveError.integrity(problems)) {
            _ = try ArchiveCodec.decode(data)
        }
    }

    @Test func aRefundThatOffsetsSomethingOtherThanAnExpenseIsRefused() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let seeded = try seededPayload(context, defaults: defaults)
        var payload = seeded.payload
        // The receipt is a real movement in the file, so the link is not dangling: it is simply not
        // an expense, which is what a refund may not name.
        try mutate(&payload, transaction: seeded.refundID) { $0.linkedTransactionID = seeded.receiptID }

        let problems = ArchiveCodec.validate(payload)
        #expect(problems.contains { $0.contains("not an expense") })
        let data = try ArchiveCodec.encode(payload)
        #expect(throws: ArchiveError.integrity(problems)) {
            _ = try ArchiveCodec.decode(data)
        }
    }

    @Test func aRefundInADifferentCurrencyFromItsExpenseIsRefused() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let seeded = try seededPayload(context, defaults: defaults)
        var payload = seeded.payload
        try mutate(&payload, transaction: seeded.refundID) { $0.currencyCode = "USD" }

        let problems = ArchiveCodec.validate(payload)
        #expect(problems.contains { $0.contains("different currency") })
        let data = try ArchiveCodec.encode(payload)
        #expect(throws: ArchiveError.integrity(problems)) {
            _ = try ArchiveCodec.decode(data)
        }
    }

    @Test func aRefundInADifferentCategoryFromItsExpenseIsRefused() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let seeded = try seededPayload(context, defaults: defaults)
        var payload = seeded.payload
        let transport = try category(context, "Transport")
        try mutate(&payload, transaction: seeded.refundID) { $0.categoryID = transport.id }

        let problems = ArchiveCodec.validate(payload)
        #expect(problems.contains { $0.contains("different category") })
        let data = try ArchiveCodec.encode(payload)
        #expect(throws: ArchiveError.integrity(problems)) {
            _ = try ArchiveCodec.decode(data)
        }
    }

    @Test func refundsThatAddUpToMoreThanTheExpenseAreRefused() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let seeded = try seededPayload(context, defaults: defaults)
        var payload = seeded.payload
        // The expense records 600 and the refund 150; 700 is one refund too large on its own.
        try mutate(&payload, transaction: seeded.refundID) { $0.amountCanonical = "700" }

        let problems = ArchiveCodec.validate(payload)
        #expect(problems.contains { $0.contains("add up to more than the expense records") })
        let data = try ArchiveCodec.encode(payload)
        #expect(throws: ArchiveError.integrity(problems)) {
            _ = try ArchiveCodec.decode(data)
        }
    }

    @Test func aMergeThatWouldOverdrawAnExpenseIsRefused() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (expense, refund, receipt) = try seedRegister(source)
        let payload = try exported(source, defaults: defaults)

        // A store restored from this file and then changed on its own: the file's own refunds are
        // sound, and they overdraw the expense only once they are added to what the store holds.
        let target = try makeContext()
        _ = try ArchiveImporter.replace(payload, into: target, defaults: defaults)
        let groceries = try category(target, "Groceries")
        try TransactionManagement.delete(id: refund.id, in: target)
        let replacement = try TransactionManagement.create(
            try draft(
                kind: .refund,
                amount: "500.00",
                date: "2026-01-20",
                description: "Coat returned again",
                categoryID: groceries.id,
                refundedTransactionID: expense.id
            ),
            accountingDay: 1,
            in: target
        )
        try target.save()

        let expected = ["refunds against \(expense.id) add up to more than the expense records"]
        // The refusal is a projection of the merge, so the preview reports it as well, and it is
        // reached before the merge writes anything.
        #expect(throws: ArchiveError.integrity(expected)) {
            _ = try ArchiveImporter.previewMerge(payload, into: target)
        }
        #expect(throws: ArchiveError.integrity(expected)) {
            _ = try ArchiveImporter.merge(payload, into: target, defaults: defaults)
        }
        // The refusal left the store exactly as it was: the expense, the receipt the replace wrote,
        // and the store's own refund. The file's refund is not among them, which is the part a count
        // alone cannot say.
        #expect(
            Set(try target.fetch(FetchDescriptor<TransactionRecord>()).map(\.id))
                == Set([expense.id, receipt.id, replacement.id])
        )
        #expect(try TransactionManagement.refundsAgainst(id: expense.id, in: target).map(\.amountCanonical) == ["500"])
    }

}
