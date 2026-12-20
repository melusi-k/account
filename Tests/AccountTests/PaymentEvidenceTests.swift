import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Account

/// #286: what may be attached to a payment, and what happens to it afterwards.
///
/// Every test here works on a directory of its own, so nothing touches the app's real evidence. What
/// is proved is the policy (what is allowed and how much), the lifecycle (remove, delete with the
/// payment, sweep on launch) and the two failures that would cost someone their proof: a damaged
/// manifest and a file that has gone.
struct PaymentEvidenceTests {
    private func makeStore() throws -> (store: PaymentEvidenceStore, root: URL) {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "payment-evidence-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (PaymentEvidenceStore(root: root), root)
    }

    private func jpeg(_ bytes: Int = 2048) -> Data {
        Data(repeating: 0x42, count: bytes)
    }

    @Test("A photo attached to a payment is stored and reported with its size and its own name")
    func attachingAPhotoStoresIt() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let paymentID = UUID()

        let evidence = try store.add(
            jpeg(4096), contentType: .jpeg, originalName: "receipt.jpg", to: paymentID
        )

        #expect(evidence.byteCount == 4096)
        #expect(evidence.originalName == "receipt.jpg")
        #expect(evidence.displayName == "receipt.jpg")
        #expect(evidence.isPDF == false)
        #expect(store.isAvailable(evidence, paymentID: paymentID))
        #expect(FileManager.default.fileExists(atPath: store.fileURL(for: evidence, paymentID: paymentID).path))
        #expect(store.count(for: paymentID) == 1)
    }

    @Test("A PDF is accepted and recognised as one")
    func attachingAPDFIsAccepted() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let paymentID = UUID()

        let evidence = try store.add(
            Data("%PDF-1.4".utf8), contentType: .pdf, originalName: "invoice.pdf", to: paymentID
        )

        #expect(evidence.isPDF)
        #expect(evidence.displayName == "invoice.pdf")
    }

    @Test("A file that is neither a photo nor a PDF is refused, and its type is named")
    func anUnsupportedTypeIsRefused() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let paymentID = UUID()

        #expect(throws: PaymentEvidenceError.unsupportedType(UTType.plainText.identifier)) {
            try store.add(Data("hello".utf8), contentType: .plainText, originalName: "notes.txt", to: paymentID)
        }
        #expect(store.count(for: paymentID) == 0)
    }

    @Test("A file over the 8 MB limit is refused rather than shrunk")
    func aFileOverTheLimitIsRefused() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let paymentID = UUID()
        let oversized = PaymentEvidenceRules.maximumFileByteCount + 1

        #expect(throws: PaymentEvidenceError.fileTooLarge(oversized)) {
            try store.add(jpeg(oversized), contentType: .jpeg, originalName: "huge.jpg", to: paymentID)
        }
        #expect(store.count(for: paymentID) == 0)
    }

    @Test("A file exactly at the limit is accepted")
    func aFileAtTheLimitIsAccepted() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let paymentID = UUID()

        let evidence = try store.add(
            jpeg(PaymentEvidenceRules.maximumFileByteCount),
            contentType: .jpeg,
            originalName: "big.jpg",
            to: paymentID
        )

        #expect(evidence.byteCount == PaymentEvidenceRules.maximumFileByteCount)
    }

    @Test("A fourth file on one payment is refused, and the three already there stay")
    func aFourthFileIsRefused() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let paymentID = UUID()

        for index in 0..<PaymentEvidenceRules.maximumFilesPerPayment {
            try store.add(jpeg(), contentType: .jpeg, originalName: "\(index).jpg", to: paymentID)
        }
        #expect(store.count(for: paymentID) == 3)

        #expect(throws: PaymentEvidenceError.paymentAlreadyHasTooManyFiles) {
            try store.add(jpeg(), contentType: .jpeg, originalName: "fourth.jpg", to: paymentID)
        }
        #expect(store.count(for: paymentID) == 3)
    }

    @Test("An empty file is refused")
    func anEmptyFileIsRefused() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(throws: PaymentEvidenceError.emptyFile) {
            try store.add(Data(), contentType: .jpeg, originalName: "empty.jpg", to: UUID())
        }
    }

    @Test("Removing one file leaves the others on the payment")
    func removingOneFileLeavesTheOthers() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let paymentID = UUID()
        let first = try store.add(jpeg(), contentType: .jpeg, originalName: "a.jpg", to: paymentID)
        let second = try store.add(jpeg(), contentType: .png, originalName: "b.png", to: paymentID)

        try store.remove(first, from: paymentID)

        #expect(store.count(for: paymentID) == 1)
        #expect(store.evidence(for: paymentID).map(\.storedName) == [second.storedName])
        #expect(FileManager.default.fileExists(atPath: store.fileURL(for: first, paymentID: paymentID).path) == false)
    }

    @Test("Removing the last file removes the payment's directory as well")
    func removingTheLastFileRemovesTheDirectory() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let paymentID = UUID()
        let evidence = try store.add(jpeg(), contentType: .jpeg, originalName: "a.jpg", to: paymentID)

        try store.remove(evidence, from: paymentID)

        #expect(store.count(for: paymentID) == 0)
        #expect(FileManager.default.fileExists(atPath: store.directory(for: paymentID).path) == false)
    }

    @Test("Deleting a payment deletes its evidence")
    func deletingAPaymentDeletesItsEvidence() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let paymentID = UUID()
        try store.add(jpeg(), contentType: .jpeg, originalName: "a.jpg", to: paymentID)
        try store.add(jpeg(), contentType: .pdf, originalName: "b.pdf", to: paymentID)

        try store.removeAll(for: paymentID)

        #expect(store.count(for: paymentID) == 0)
        #expect(FileManager.default.fileExists(atPath: store.directory(for: paymentID).path) == false)
    }

    @Test("The sweep deletes evidence for a payment that no longer exists and keeps the rest")
    func theSweepDeletesOrphansOnly() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let kept = UUID()
        let deleted = UUID()
        try store.add(jpeg(), contentType: .jpeg, originalName: "kept.jpg", to: kept)
        try store.add(jpeg(), contentType: .jpeg, originalName: "gone.jpg", to: deleted)
        try store.add(jpeg(), contentType: .pdf, originalName: "gone.pdf", to: deleted)

        let removed = try store.sweepOrphans(keeping: [kept])

        #expect(removed == 2)
        #expect(store.count(for: kept) == 1)
        #expect(FileManager.default.fileExists(atPath: store.directory(for: deleted).path) == false)
    }

    @Test("The sweep leaves a directory it does not recognise alone")
    func theSweepIgnoresDirectoriesItDoesNotOwn() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let stranger = root.appending(path: "backups", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stranger, withIntermediateDirectories: true)

        let removed = try store.sweepOrphans(keeping: [])

        #expect(removed == 0)
        #expect(FileManager.default.fileExists(atPath: stranger.path))
    }

    @Test("A file that has gone is still listed, and reported as unavailable")
    func aMissingFileIsReportedUnavailable() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let paymentID = UUID()
        let evidence = try store.add(jpeg(), contentType: .jpeg, originalName: "a.jpg", to: paymentID)

        // What a restore does: the record of the evidence survives, the file does not.
        try FileManager.default.removeItem(at: store.fileURL(for: evidence, paymentID: paymentID))

        #expect(store.count(for: paymentID) == 1)
        #expect(store.isAvailable(evidence, paymentID: paymentID) == false)
        #expect(store.data(for: evidence, paymentID: paymentID) == nil)
    }

    @Test("The sweep drops an entry whose file has gone")
    func theSweepDropsMissingFiles() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let paymentID = UUID()
        let evidence = try store.add(jpeg(), contentType: .jpeg, originalName: "a.jpg", to: paymentID)
        try FileManager.default.removeItem(at: store.fileURL(for: evidence, paymentID: paymentID))

        let removed = try store.sweepOrphans(keeping: [paymentID])

        #expect(removed == 1)
        #expect(store.count(for: paymentID) == 0)
    }

    @Test("A damaged manifest costs the file's name, never the file")
    func aDamagedManifestIsRebuiltFromTheFiles() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let paymentID = UUID()
        let evidence = try store.add(jpeg(1024), contentType: .jpeg, originalName: "receipt.jpg", to: paymentID)
        try Data("not a manifest".utf8).write(to: store.directory(for: paymentID).appending(path: "manifest.json"))

        let recovered = store.evidence(for: paymentID)
        let only = try #require(recovered.first)

        #expect(recovered.count == 1)
        #expect(only.storedName == evidence.storedName)
        #expect(only.byteCount == 1024)
        #expect(only.contentTypeIdentifier == UTType.jpeg.identifier)
        #expect(store.isAvailable(only, paymentID: paymentID))
    }

    @Test("Evidence is listed oldest first")
    func evidenceIsListedOldestFirst() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let paymentID = UUID()
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        try store.add(jpeg(), contentType: .jpeg, originalName: "later.jpg", to: paymentID, now: base.addingTimeInterval(120))
        try store.add(jpeg(), contentType: .pdf, originalName: "first.pdf", to: paymentID, now: base)

        #expect(store.evidence(for: paymentID).map(\.displayName) == ["first.pdf", "later.jpg"])
    }

    @Test("A payment with nothing attached reports nothing, and the sweep does not invent a directory")
    func anEmptyPaymentReportsNothing() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let paymentID = UUID()

        #expect(store.evidence(for: paymentID).isEmpty)
        #expect(store.count(for: paymentID) == 0)
        #expect(try store.sweepOrphans(keeping: [paymentID]) == 0)
        #expect(FileManager.default.fileExists(atPath: store.directory(for: paymentID).path) == false)
    }
}
