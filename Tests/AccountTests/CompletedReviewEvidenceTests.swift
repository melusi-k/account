import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Account

/// #286: what a completed period says about proof, and the line it must not cross.
///
/// Three rules, each of which the screen would get wrong in a plausible way:
/// a period completed before proof was recorded must not read as zero, what was frozen must not be
/// quietly replaced by what is on the device now, and neither sentence may suggest the payment was
/// verified by a file.
struct CompletedReviewEvidenceTests {
    @Test("A period with no recorded count says so instead of showing zero")
    func noCountIsNotZero() {
        #expect(CompletedReviewEvidence.frozenLabel(nil) == nil)
        #expect(CompletedReviewEvidence.currentLabel(0, frozen: nil) == nil)
        #expect(CompletedReviewEvidence.notRecordedLabel == "Proof was not recorded when this period was completed.")
    }

    @Test("The frozen sentence states the count as it stood")
    func theFrozenSentence() {
        #expect(CompletedReviewEvidence.frozenLabel(0) == "No proof was attached when this period was completed.")
        #expect(CompletedReviewEvidence.frozenLabel(1) == "1 payment had proof when this period was completed.")
        #expect(CompletedReviewEvidence.frozenLabel(3) == "3 payments had proof when this period was completed.")
    }

    @Test("The current sentence says what is on the device now, without rewriting the period")
    func theCurrentSentence() {
        #expect(
            CompletedReviewEvidence.currentLabel(0, frozen: 2)
                == "The files attached at completion are not on this device any more."
        )
        #expect(CompletedReviewEvidence.currentLabel(0, frozen: 0) == "No files are on this device now.")
        #expect(
            CompletedReviewEvidence.currentLabel(1, frozen: 1)
                == "1 payment on this line has proof on this device now."
        )
        #expect(
            CompletedReviewEvidence.currentLabel(3, frozen: 2)
                == "3 payments on this line have proof on this device now."
        )
    }

    @Test("Neither sentence claims the payment is verified")
    func neitherSentenceVerifies() {
        for count in [0, 1, 4] {
            let frozen = CompletedReviewEvidence.frozenLabel(count) ?? ""
            let current = CompletedReviewEvidence.currentLabel(count, frozen: count) ?? ""
            for sentence in [frozen, current] {
                let lowered = sentence.lowercased()
                #expect(!lowered.contains("verified"))
                #expect(!lowered.contains("confirmed"))
                #expect(!lowered.contains("proves"))
            }
        }
    }

    @Test("Availability counts the payments among the line's records that still have a file")
    func availabilityCountsLiveFiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "completed-evidence-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PaymentEvidenceStore(root: root)

        let withFile = UUID()
        let withoutFile = UUID()
        let commitmentID = UUID()
        try store.add(Data(repeating: 0x1, count: 32), contentType: .jpeg, originalName: "a.jpg", to: withFile)

        let sourceIDs = [commitmentID, withFile, withoutFile].map(\.uuidString)
        #expect(CompletedReviewEvidence.availablePayments(sourceIDs: sourceIDs, store: store) == 1)

        // A file deleted after the period was completed changes this number and nothing else.
        try store.removeAll(for: withFile)
        #expect(CompletedReviewEvidence.availablePayments(sourceIDs: sourceIDs, store: store) == 0)
    }

    @Test("An id that is not a UUID is skipped rather than counted")
    func unreadableIDsAreSkipped() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "completed-evidence-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PaymentEvidenceStore(root: root)

        #expect(CompletedReviewEvidence.availablePayments(sourceIDs: ["not-a-uuid"], store: store) == 0)
    }
}
