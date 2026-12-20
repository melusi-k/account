import Foundation
import SwiftData
import Testing
import UniformTypeIdentifiers
@testable import Account

/// #286: the evidence a payment carries is removed when the payment is, and the launch sweep cleans
/// up what the deletion hooks could not see.
///
/// These two are the wiring, not the rules: `PaymentEvidenceTests` covers the store itself. What is
/// proved here is that deleting a movement through the app takes its files with it, and that a store
/// which never saw the files, which is what a restore produces, does not leave them behind.
@MainActor
struct PaymentEvidenceLifecycleTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container.mainContext
    }

    private func makeStore() throws -> (store: PaymentEvidenceStore, root: URL) {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "evidence-lifecycle-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (PaymentEvidenceStore(root: root), root)
    }

    private func expense(_ context: ModelContext, amount value: String = "250.00") throws -> TransactionRecord {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        let category = try #require(
            try FinancialCategoryManagement.category(matchingImportedLabel: "Groceries", in: context)
        )
        var draft = TransactionDraft()
        draft.kind = .expense
        draft.amount = try DecimalAmount(value: value, currencyCode: "ZAR")
        draft.date = try CivilDate(iso8601: "2026-12-04")
        draft.descriptionText = "Groceries"
        draft.categoryID = category.id
        return try TransactionManagement.create(draft, accountingDay: 1, in: context)
    }

    @Test("Deleting a payment deletes the evidence attached to it")
    func deletingAPaymentDeletesItsEvidence() throws {
        let context = try makeContext()
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let payment = try expense(context)
        try store.add(Data(repeating: 0x7, count: 512), contentType: .jpeg, originalName: "slip.jpg", to: payment.id)
        #expect(store.count(for: payment.id) == 1)

        try TransactionManagement.delete(id: payment.id, in: context, evidence: store)

        #expect(store.count(for: payment.id) == 0)
        #expect(FileManager.default.fileExists(atPath: store.directory(for: payment.id).path) == false)
    }

    @Test("Deleting one payment leaves another payment's evidence alone")
    func deletingOnePaymentLeavesTheOther() throws {
        let context = try makeContext()
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let deleted = try expense(context, amount: "100.00")
        let kept = try expense(context, amount: "200.00")
        try store.add(Data(repeating: 0x1, count: 64), contentType: .pdf, originalName: "one.pdf", to: deleted.id)
        try store.add(Data(repeating: 0x2, count: 64), contentType: .pdf, originalName: "two.pdf", to: kept.id)

        try TransactionManagement.delete(id: deleted.id, in: context, evidence: store)

        #expect(store.count(for: deleted.id) == 0)
        #expect(store.count(for: kept.id) == 1)
    }

    @Test("The launch sweep removes evidence for a payment the store no longer holds")
    func theLaunchSweepRemovesOrphans() throws {
        let context = try makeContext()
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let live = try expense(context)
        let gone = UUID()
        try store.add(Data(repeating: 0x3, count: 128), contentType: .jpeg, originalName: "live.jpg", to: live.id)
        try store.add(Data(repeating: 0x4, count: 128), contentType: .jpeg, originalName: "gone.jpg", to: gone.id)

        let removed = PaymentEvidenceSweeper.sweep(in: context, store: store)

        #expect(removed == 1)
        #expect(store.count(for: live.id) == 1)
        #expect(FileManager.default.fileExists(atPath: store.directory(for: gone).path) == false)
    }

    @Test("The sweep leaves a payment that still exists untouched, even with no evidence attached")
    func theSweepLeavesAPaymentWithNoEvidenceAlone() throws {
        let context = try makeContext()
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let payment = try expense(context)

        #expect(PaymentEvidenceSweeper.sweep(in: context, store: store) == 0)
        #expect(store.count(for: payment.id) == 0)
    }
}
