import Foundation
import UniformTypeIdentifiers

// Attaching a file that arrived through the Share Extension. App-only: the extension writes files
// into the shared inbox and never touches the evidence store, which is why this lives apart from
// the inbox itself (#398).

// MARK: - Attaching a shared file

extension PaymentEvidenceStore {
    /// The entry already holding exactly these bytes, when the payment carries them.
    ///
    /// Evidence is files, so identity is the bytes: the same screenshot shared twice, or picked in
    /// the app after being shared, is one attachment rather than two identical ones counting against
    /// the three-file limit.
    func entry(matching data: Data, for paymentID: UUID) -> PaymentEvidence? {
        evidence(for: paymentID).first { entry in
            entry.byteCount == data.count && self.data(for: entry, paymentID: paymentID) == data
        }
    }

    /// Attaches a file unless the payment already carries exactly these bytes.
    @discardableResult
    func addUnique(
        _ data: Data,
        contentType: UTType,
        originalName: String?,
        to paymentID: UUID,
        now: Date = .now
    ) throws -> PaymentEvidence {
        if let existing = entry(matching: data, for: paymentID) {
            return existing
        }
        return try add(data, contentType: contentType, originalName: originalName, to: paymentID, now: now)
    }
}
