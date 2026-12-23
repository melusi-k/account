import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Account

/// FIN-398 (issue #398): the Share Extension's hand-off. These tests hold the parts the two open
/// product questions do not touch: the same refusals as the in-app picker, the file crossing into
/// the shared container unchanged, one file per identical share, and no double-storing when the
/// same bytes reach a payment twice.
struct SharedEvidenceInboxTests {

    // MARK: Fixtures

    private func temporaryInbox() -> SharedEvidenceInbox {
        SharedEvidenceInbox(
            root: URL.temporaryDirectory
                .appending(path: "evidence-inbox-\(UUID().uuidString)", directoryHint: .isDirectory)
        )
    }

    private func temporaryStore() -> PaymentEvidenceStore {
        PaymentEvidenceStore(
            root: URL.temporaryDirectory
                .appending(path: "evidence-store-\(UUID().uuidString)", directoryHint: .isDirectory)
        )
    }

    private func bytes(_ count: Int) -> Data {
        Data(repeating: 0x41, count: count)
    }

    // MARK: What waits in the inbox

    @Test func aSharedFileWaitsInTheInboxWithItsTypeAndSize() throws {
        let inbox = temporaryInbox()
        let data = Data("a receipt".utf8)

        let stored = try inbox.store(data: data, contentType: .pdf, originalName: "March receipt.pdf")

        #expect(stored.byteCount == data.count)
        #expect(stored.contentTypeIdentifier == UTType.pdf.identifier)
        #expect(stored.originalName == "March receipt.pdf")

        let pending = inbox.pending()
        #expect(pending.count == 1)
        let written = try Data(contentsOf: pending[0].url)
        #expect(written == data)
    }

    @Test func anEmptyInboxHasNothingPending() {
        #expect(temporaryInbox().pending().isEmpty)
    }

    // MARK: The in-app refusals, applied before the file is written

    @Test func anEmptyFileIsRefused() {
        let inbox = temporaryInbox()

        #expect(throws: PaymentEvidenceError.emptyFile) {
            try inbox.store(data: Data(), contentType: .pdf, originalName: nil)
        }
        #expect(inbox.pending().isEmpty)
    }

    @Test func aTypeEvidenceCannotHoldIsRefused() {
        let inbox = temporaryInbox()

        #expect(throws: PaymentEvidenceError.unsupportedType(UTType.json.identifier)) {
            try inbox.store(data: Data("{}".utf8), contentType: .json, originalName: "notes.json")
        }
        #expect(inbox.pending().isEmpty)
    }

    @Test func aFileOverTheLimitIsRefused() {
        let inbox = temporaryInbox()
        let over = bytes(PaymentEvidenceRules.maximumFileByteCount + 1)

        #expect(throws: PaymentEvidenceError.fileTooLarge(over.count)) {
            try inbox.store(data: over, contentType: .jpeg, originalName: "photo.jpg")
        }
        #expect(inbox.pending().isEmpty)
    }

    // MARK: One file per identical share

    @Test func sharingTheSameFileTwiceLeavesOneFile() throws {
        let inbox = temporaryInbox()
        let data = Data("same screenshot".utf8)

        let first = try inbox.store(data: data, contentType: .png, originalName: "shot.png")
        let second = try inbox.store(data: data, contentType: .png, originalName: "shot.png")

        #expect(first.url == second.url)
        #expect(inbox.pending().count == 1)
    }

    @Test func sharingTwoDifferentFilesLeavesTwo() throws {
        let inbox = temporaryInbox()

        _ = try inbox.store(data: Data("one".utf8), contentType: .png, originalName: "one.png")
        _ = try inbox.store(data: Data("two".utf8), contentType: .png, originalName: "two.png")

        #expect(inbox.pending().count == 2)
    }

    // MARK: Taking it, and the name it carries

    @Test func discardingRemovesTheFileAndIsSafeToRepeat() throws {
        let inbox = temporaryInbox()
        let stored = try inbox.store(data: Data("receipt".utf8), contentType: .pdf, originalName: nil)

        try inbox.discard(stored)
        #expect(inbox.pending().isEmpty)
        // A second consumer racing the first is not an error.
        try inbox.discard(stored)
    }

    @Test func theOriginalNameSurvivesWithoutTrustingIt() throws {
        let inbox = temporaryInbox()

        let stored = try inbox.store(
            data: Data("receipt".utf8),
            contentType: .pdf,
            originalName: "../../March receipt.pdf"
        )

        let pending = inbox.pending()
        #expect(pending.count == 1)
        #expect(pending[0].originalName == "..-..-March receipt")
        #expect(!stored.url.lastPathComponent.contains("/"))
        #expect(pending[0].contentTypeIdentifier == UTType.pdf.identifier)
    }

    @Test func aNameWithNoOriginalNameStillReadsAsEvidence() throws {
        let inbox = temporaryInbox()

        _ = try inbox.store(data: Data("photo".utf8), contentType: .jpeg, originalName: nil)

        let pending = inbox.pending()
        #expect(pending.count == 1)
        #expect(pending[0].originalName == nil)
        #expect(pending[0].contentTypeIdentifier == UTType.jpeg.identifier)
    }

    // MARK: The inbox is a hand-off, not a holding area

    @Test func aFileLeftBehindByAnUnfinishedShareIsGoneAtTheNextLaunch() throws {
        let inbox = temporaryInbox()
        _ = try inbox.store(data: Data("statement".utf8), contentType: .pdf, originalName: "statement.pdf")

        // Nothing is importing it, so the sweep at launch takes it.
        let removed = try inbox.sweep()

        #expect(removed == 1)
        #expect(inbox.pending().isEmpty)
    }

    @Test func aFileBeingImportedSurvivesTheSweep() throws {
        let inbox = temporaryInbox()
        let stored = try inbox.store(data: Data("statement".utf8), contentType: .pdf, originalName: nil)

        let keptRemoved = try inbox.sweep(keeping: [stored.id])
        #expect(keptRemoved == 0)
        #expect(inbox.pending().count == 1)

        // Once the import is over, the next sweep takes it if it was never attached.
        #expect(try inbox.sweep() == 1)
        #expect(inbox.pending().isEmpty)
    }

    @Test func theSweepCountsWhatItRemovedAndIsSafeToRepeat() throws {
        let inbox = temporaryInbox()
        _ = try inbox.store(data: Data("one".utf8), contentType: .png, originalName: nil)
        _ = try inbox.store(data: Data("two".utf8), contentType: .pdf, originalName: nil)

        #expect(try inbox.sweep() == 2)
        #expect(try inbox.sweep() == 0)
    }

    @Test func theSweepAlsoTakesAFileEvidenceCannotHold() throws {
        let inbox = temporaryInbox()
        // A file the app did not write, of a type evidence cannot hold: still not left in the group.
        try FileManager.default.createDirectory(at: inbox.root, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: inbox.root.appending(path: "stray.json"))

        #expect(try inbox.sweep() == 1)
        #expect(inbox.pending().isEmpty)
    }

    // MARK: Attaching the same bytes twice

    @Test func attachingTheSameBytesTwiceDoesNotDoubleStore() throws {
        let store = temporaryStore()
        let paymentID = UUID()
        let data = Data("a receipt".utf8)

        let first = try store.addUnique(data, contentType: .pdf, originalName: "receipt.pdf", to: paymentID)
        let second = try store.addUnique(data, contentType: .pdf, originalName: "receipt.pdf", to: paymentID)

        #expect(first.storedName == second.storedName)
        #expect(store.count(for: paymentID) == 1)
    }

    @Test func attachingDifferentBytesStoresBoth() throws {
        let store = temporaryStore()
        let paymentID = UUID()

        _ = try store.addUnique(Data("one".utf8), contentType: .pdf, originalName: nil, to: paymentID)
        _ = try store.addUnique(Data("two".utf8), contentType: .pdf, originalName: nil, to: paymentID)

        #expect(store.count(for: paymentID) == 2)
    }
}
