import Foundation
import UniformTypeIdentifiers

// The approved evidence rules and the words for each refusal, in a file of their own so the app and
// the Share Extension compile the same limits rather than two copies that could drift apart (#398).

/// What may be attached to a payment, and how much of it.
///
/// The limits are the approved ones: three files per payment at 8 MB each, images and PDFs only.
/// A file that is neither is refused rather than stored unreadable, and a file over the limit is
/// refused rather than quietly downscaled: a receipt that has been shrunk until it cannot be read
/// proves nothing, so the original bytes are what is kept or nothing is.
enum PaymentEvidenceRules {
    /// 8 MB, the most one file may be.
    static let maximumFileByteCount = 8 * 1024 * 1024
    /// Three files, the most one payment may carry.
    static let maximumFilesPerPayment = 3

    /// JPEG, PNG, HEIC and PDF. HEIC is what an iPhone camera writes, so a photographed receipt is
    /// accepted without a conversion step that could lose detail.
    static let allowedTypeIdentifiers: [String] = [
        UTType.jpeg.identifier,
        UTType.png.identifier,
        UTType.heic.identifier,
        UTType.pdf.identifier
    ]

    /// True when the type is one of the four this feature stores.
    static func allows(_ contentType: UTType) -> Bool {
        allowedTypeIdentifiers.contains(contentType.identifier)
    }
}

/// Why a file was not attached. Every case is a fact about the file or the payment, and the caller
/// shows it: nothing is dropped silently.
enum PaymentEvidenceError: Error, Equatable {
    /// The file held no bytes.
    case emptyFile
    /// The file is larger than the per-file limit, with its size.
    case fileTooLarge(Int)
    /// The file is not an image or a PDF, with the type it claimed to be.
    case unsupportedType(String)
    /// The payment already carries the maximum number of files.
    case paymentAlreadyHasTooManyFiles

    /// What the person is told. Plain, and never a judgement about the file they chose.
    var reason: String {
        switch self {
        case .emptyFile:
            return "That file is empty, so there is nothing to attach."
        case .fileTooLarge(let byteCount):
            let limit = PaymentEvidenceRules.maximumFileByteCount / (1024 * 1024)
            let size = String(format: "%.1f", Double(byteCount) / Double(1024 * 1024))
            return "That file is \(size) MB. Evidence can be up to \(limit) MB."
        case .unsupportedType(let identifier):
            return "Evidence can be a photo or a PDF. \(identifier) is neither."
        case .paymentAlreadyHasTooManyFiles:
            return "This payment already has \(PaymentEvidenceRules.maximumFilesPerPayment) files. Remove one to add another."
        }
    }
}
