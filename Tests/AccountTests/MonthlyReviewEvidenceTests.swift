import Foundation
import SwiftData
import Testing
import UniformTypeIdentifiers
@testable import Account

/// #286: proof on the monthly review line, and the count frozen into a completed period.
///
/// The rule these tests hold is narrow on purpose. A line states how many of its payments carry a
/// file, and nothing else: not that the payment is verified, not that the line is more paid, and not
/// a zero where there is nothing to attach a file to.
@MainActor
struct MonthlyReviewEvidenceTests {
    // MARK: Fixtures

    private func makeContainer() throws -> ModelContainer {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container
    }

    private func makeStore() throws -> (store: PaymentEvidenceStore, root: URL) {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "review-evidence-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (PaymentEvidenceStore(root: root), root)
    }

    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func commitment(_ context: ModelContext) throws -> CommitmentRecord {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let category = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var draft = CommitmentDraft()
        draft.name = "Rent"
        draft.categoryID = category.id
        draft.kind = .recurring
        draft.recurringFirstDueDate = try date("2026-01-05")
        draft.recurringActivationDate = try date("2026-01-05")
        draft.recurringFrequency = .monthly
        draft.amountText = "9500.00"
        draft.currencyCode = "ZAR"
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let record = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
        try context.save()
        return record
    }

    @discardableResult
    private func payment(
        _ context: ModelContext,
        toward commitment: CommitmentRecord,
        amount value: String,
        on day: String
    ) throws -> TransactionRecord {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        let category = try #require(
            try FinancialCategoryManagement.category(matchingImportedLabel: "Housing", in: context)
        )
        var draft = TransactionDraft()
        draft.kind = .expense
        draft.amount = try DecimalAmount(value: value, currencyCode: "ZAR")
        draft.date = try date(day)
        draft.descriptionText = "Payment"
        draft.categoryID = category.id
        draft.linkedCommitmentID = commitment.id
        return try TransactionManagement.create(draft, accountingDay: 1, in: context)
    }

    private func review(
        _ context: ModelContext,
        store: PaymentEvidenceStore
    ) throws -> MonthlyReview {
        let period = try AccountingCalendarEngine.period(containing: try date("2026-01-20"), accountingDay: 1)
        return try MonthlyReviewEngine.review(
            period: period,
            today: try date("2026-01-20"),
            in: context,
            evidence: store
        )
    }

    private func commitmentLine(_ review: MonthlyReview) throws -> ReviewLine {
        try #require(review.lines.first { $0.key.hasPrefix("commitment|") })
    }

    // MARK: Tests

    @Test("A line counts only the payments that carry proof")
    func aLineCountsOnlyPaymentsWithProof() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let rent = try commitment(context)
        let withProof = try payment(context, toward: rent, amount: "4000.00", on: "2026-01-05")
        _ = try payment(context, toward: rent, amount: "5500.00", on: "2026-01-06")
        try store.add(Data(repeating: 0x9, count: 256), contentType: .pdf, originalName: "slip.pdf", to: withProof.id)

        let line = try commitmentLine(try review(context, store: store))

        #expect(line.evidenceCount == 1)
    }

    @Test("A line whose payments carry nothing says zero, not nothing at all")
    func aLineWithNoProofSaysZero() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let rent = try commitment(context)
        _ = try payment(context, toward: rent, amount: "9500.00", on: "2026-01-05")

        let line = try commitmentLine(try review(context, store: store))

        #expect(line.evidenceCount == 0)
    }

    @Test("A line with no payments has no count to state")
    func aLineWithNoPaymentsHasNoCount() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        _ = try commitment(context)

        let line = try commitmentLine(try review(context, store: store))

        #expect(line.evidenceCount == nil)
    }

    @Test("The completed payload carries the count as it stood")
    func thePayloadCarriesTheCount() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let rent = try commitment(context)
        let paid = try payment(context, toward: rent, amount: "9500.00", on: "2026-01-05")
        try store.add(Data(repeating: 0x5, count: 128), contentType: .jpeg, originalName: "slip.jpg", to: paid.id)

        let json = try MonthlyReviewManagement.payloadJSON(for: try review(context, store: store))
        let payload = try JSONDecoder().decode(MonthlyReviewPayloadV1.self, from: Data(json.utf8))
        let line = try #require(payload.sections.flatMap(\.lines).first { $0.key.hasPrefix("commitment|") })

        #expect(line.evidenceCount == 1)
    }

    @Test("A payload written before this field decodes with no count rather than a zero")
    func anOlderPayloadDecodes() throws {
        let json = """
        {"formatVersion":1,"periodStartISO":"2026-01-01","periodEndISO":"2026-01-31","sections":[
          {"kind":"commitments","title":"Commitments","state":"stated","gaps":[],
           "lines":[{"key":"commitment|ABC","title":"Rent","state":"paid","sourceIDs":[]}]}]}
        """

        let payload = try JSONDecoder().decode(MonthlyReviewPayloadV1.self, from: Data(json.utf8))
        let line = try #require(payload.sections.first?.lines.first)

        #expect(line.evidenceCount == nil)
        #expect(line.title == "Rent")
    }

    @Test("The wording never claims the payment is verified")
    func theWordingIsAFact() {
        #expect(MonthlyReviewCopy.evidenceLabel(0) == "No proof attached.")
        #expect(MonthlyReviewCopy.evidenceLabel(1) == "Proof attached to 1 payment.")
        #expect(MonthlyReviewCopy.evidenceLabel(3) == "Proof attached to 3 payments.")
    }
}
