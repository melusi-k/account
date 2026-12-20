import Foundation
import SwiftData
import UniformTypeIdentifiers

// #286: proof attached to one payment.
//
// A payment is a movement in the register, and its identity is that movement's own id, so evidence
// hangs off the movement and off nothing else: not the commitment, not the month. That is what makes
// "which payment is this for" answerable without asking, and what makes deleting the payment delete
// its proof.
//
// Evidence is files, not a stored record. Each payment gets a directory named after its id, a small
// manifest lists what is in it, and that is the whole truth. Attaching evidence therefore changes no
// stored schema and needs no migration, which matters more than the convenience of a query: a schema
// version is the one thing in this app that can make someone's store unopenable. The cost is that
// evidence presence is read from the disk rather than from a record, and the price of that is paid
// once, in this file.
//
// Nothing here can verify a payment, settle an occurrence or change a financial value. Evidence is a
// fact the person recorded, shown beside the payment; it never becomes part of the arithmetic.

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

/// One file attached to a payment.
struct PaymentEvidence: Equatable, Identifiable, Sendable {
    /// The name the file is stored under. Unique inside its payment's directory, and stable across
    /// launches, so it identifies the file.
    let storedName: String
    let contentTypeIdentifier: String
    let byteCount: Int
    let addedAt: Date
    /// The name the file had when it was picked, when the picker gave one. Shown instead of the
    /// stored name, which is not meant to be read.
    let originalName: String?

    var id: String { storedName }

    /// What to call the file on screen.
    var displayName: String {
        guard let originalName, !originalName.isEmpty else {
            return contentTypeIdentifier == UTType.pdf.identifier ? "PDF" : "Photo"
        }
        return originalName
    }

    /// True when the type is a PDF, so the caller can pick a reader or an image view.
    var isPDF: Bool { contentTypeIdentifier == UTType.pdf.identifier }
}

/// The files attached to payments, on this device.
///
/// Local only: nothing here uploads, shares or syncs, and the archive does not carry these files. A
/// restore therefore leaves the evidence behind, which is why a completed review freezes how many
/// payments carried evidence and shows current file availability separately.
struct PaymentEvidenceStore: Sendable {
    /// The directory every payment's evidence lives under.
    let root: URL

    init(root: URL = PaymentEvidenceStore.defaultRoot) {
        self.root = root
    }

    /// Where the app keeps evidence: its own Application Support directory, not Documents, so a
    /// receipt is not visible in Files and is not offered to another app.
    static var defaultRoot: URL {
        URL.applicationSupportDirectory.appending(path: "PaymentEvidence", directoryHint: .isDirectory)
    }

    /// The directory holding one payment's evidence.
    func directory(for paymentID: UUID) -> URL {
        root.appending(path: paymentID.uuidString, directoryHint: .isDirectory)
    }

    /// The file one entry names.
    func fileURL(for evidence: PaymentEvidence, paymentID: UUID) -> URL {
        directory(for: paymentID).appending(path: evidence.storedName)
    }

    /// Everything attached to one payment, oldest first.
    ///
    /// An entry whose file is gone is still listed: presence was recorded, and the caller shows that
    /// the file is not available rather than pretending nothing was ever attached.
    func evidence(for paymentID: UUID) -> [PaymentEvidence] {
        let manifest = readManifest(for: paymentID)
        if let manifest {
            return manifest.files
                .map(\.evidence)
                .sorted { ($0.addedAt, $0.storedName) < ($1.addedAt, $1.storedName) }
        }
        // No manifest, or one that cannot be read. The files themselves are the fallback, so a
        // damaged manifest costs the original names and never the evidence.
        return recoveredEvidence(for: paymentID)
    }

    /// How many files the payment carries. This is the number a completed review freezes.
    func count(for paymentID: UUID) -> Int {
        evidence(for: paymentID).count
    }

    /// True when the file behind an entry is still on this device and readable.
    func isAvailable(_ evidence: PaymentEvidence, paymentID: UUID) -> Bool {
        FileManager.default.isReadableFile(atPath: fileURL(for: evidence, paymentID: paymentID).path)
    }

    /// Attaches one file to a payment.
    ///
    /// The bytes are written before the manifest names them, so a crash between the two leaves an
    /// unreferenced file, which the next sweep removes, rather than an entry pointing at nothing.
    @discardableResult
    func add(
        _ data: Data,
        contentType: UTType,
        originalName: String?,
        to paymentID: UUID,
        now: Date = .now
    ) throws -> PaymentEvidence {
        guard !data.isEmpty else { throw PaymentEvidenceError.emptyFile }
        guard PaymentEvidenceRules.allows(contentType) else {
            throw PaymentEvidenceError.unsupportedType(contentType.identifier)
        }
        guard data.count <= PaymentEvidenceRules.maximumFileByteCount else {
            throw PaymentEvidenceError.fileTooLarge(data.count)
        }
        let existing = evidence(for: paymentID)
        guard existing.count < PaymentEvidenceRules.maximumFilesPerPayment else {
            throw PaymentEvidenceError.paymentAlreadyHasTooManyFiles
        }

        let fileManager = FileManager.default
        let directory = directory(for: paymentID)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        protect(directory)

        let extensionName = contentType.preferredFilenameExtension ?? "dat"
        let storedName = "\(Int(now.timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).\(extensionName)"
        let entry = PaymentEvidence(
            storedName: storedName,
            contentTypeIdentifier: contentType.identifier,
            byteCount: data.count,
            addedAt: now,
            originalName: originalName
        )
        try write(data, to: fileURL(for: entry, paymentID: paymentID))
        try writeManifest(existing + [entry], for: paymentID)
        return entry
    }

    /// Removes one file. The payment itself is untouched: evidence is not a payment, so removing it
    /// never changes what the register says was paid.
    func remove(_ evidence: PaymentEvidence, from paymentID: UUID) throws {
        let fileManager = FileManager.default
        let url = fileURL(for: evidence, paymentID: paymentID)
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
        let remaining = self.evidence(for: paymentID).filter { $0.storedName != evidence.storedName }
        if remaining.isEmpty {
            try removeAll(for: paymentID)
        } else {
            try writeManifest(remaining, for: paymentID)
        }
    }

    /// Removes every file a payment carries, and the directory that held them. Called when the
    /// payment itself is deleted.
    func removeAll(for paymentID: UUID) throws {
        let directory = directory(for: paymentID)
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    /// Deletes evidence for payments that no longer exist, and entries whose file has gone.
    ///
    /// This runs on launch. It is what makes "deleted with the payment" true even for a payment
    /// removed by a path that did not know about evidence, and it is what keeps a restore, which
    /// carries no files, from leaving them behind.
    @discardableResult
    func sweepOrphans(keeping paymentIDs: Set<UUID>) throws -> Int {
        let fileManager = FileManager.default
        guard let names = try? fileManager.contentsOfDirectory(atPath: root.path) else { return 0 }
        var removed = 0
        for name in names {
            let directory = root.appending(path: name, directoryHint: .isDirectory)
            guard let paymentID = UUID(uuidString: name) else {
                // Not a payment directory: not this feature's to delete.
                continue
            }
            guard paymentIDs.contains(paymentID) else {
                removed += fileCount(in: directory)
                try? fileManager.removeItem(at: directory)
                continue
            }
            guard let manifest = readManifest(for: paymentID) else { continue }
            let present = manifest.files.filter {
                fileManager.fileExists(atPath: fileURL(for: $0.evidence, paymentID: paymentID).path)
            }
            let gone = manifest.files.count - present.count
            if gone > 0 {
                removed += gone
                try? writeManifest(present.map(\.evidence), for: paymentID)
            }
        }
        return removed
    }

    /// The bytes of one file, for preview or export. Nil when the file is no longer on this device.
    func data(for evidence: PaymentEvidence, paymentID: UUID) -> Data? {
        try? Data(contentsOf: fileURL(for: evidence, paymentID: paymentID))
    }

    // MARK: - Manifest

    /// What the manifest records for one file. Written and read only by this type.
    private struct Entry: Codable, Equatable {
        let storedName: String
        let contentTypeIdentifier: String
        let byteCount: Int
        let addedAtSeconds: Double
        let originalName: String?

        var evidence: PaymentEvidence {
            PaymentEvidence(
                storedName: storedName,
                contentTypeIdentifier: contentTypeIdentifier,
                byteCount: byteCount,
                addedAt: Date(timeIntervalSince1970: addedAtSeconds),
                originalName: originalName
            )
        }

        init(evidence: PaymentEvidence) {
            self.storedName = evidence.storedName
            self.contentTypeIdentifier = evidence.contentTypeIdentifier
            self.byteCount = evidence.byteCount
            self.addedAtSeconds = evidence.addedAt.timeIntervalSince1970
            self.originalName = evidence.originalName
        }
    }

    private struct Manifest: Codable, Equatable {
        var files: [Entry]
    }

    private func manifestURL(for paymentID: UUID) -> URL {
        directory(for: paymentID).appending(path: "manifest.json")
    }

    private func readManifest(for paymentID: UUID) -> Manifest? {
        guard let data = try? Data(contentsOf: manifestURL(for: paymentID)) else { return nil }
        return try? JSONDecoder().decode(Manifest.self, from: data)
    }

    private func writeManifest(_ entries: [PaymentEvidence], for paymentID: UUID) throws {
        let manifest = Manifest(files: entries.map(Entry.init(evidence:)))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(manifest)
        try write(data, to: manifestURL(for: paymentID))
    }

    /// Rebuilds what is known about a payment's files from the files themselves. Used when the
    /// manifest is missing or unreadable, so the evidence survives a damaged manifest.
    private func recoveredEvidence(for paymentID: UUID) -> [PaymentEvidence] {
        let fileManager = FileManager.default
        let directory = directory(for: paymentID)
        guard let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else { return [] }
        return names
            .filter { $0 != "manifest.json" }
            .compactMap { name -> PaymentEvidence? in
                let url = directory.appending(path: name)
                guard let attributes = try? fileManager.attributesOfItem(atPath: url.path) else { return nil }
                let byteCount = (attributes[.size] as? NSNumber)?.intValue ?? 0
                let addedAt = attributes[.creationDate] as? Date ?? .distantPast
                let extensionName = url.pathExtension.lowercased()
                let contentType = UTType(filenameExtension: extensionName)
                return PaymentEvidence(
                    storedName: name,
                    contentTypeIdentifier: contentType?.identifier ?? UTType.data.identifier,
                    byteCount: byteCount,
                    addedAt: addedAt,
                    originalName: nil
                )
            }
            .sorted { ($0.addedAt, $0.storedName) < ($1.addedAt, $1.storedName) }
    }

    // MARK: - Files

    private func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
        protect(url)
    }

    /// Complete file protection where the platform has it: the files are unreadable while the device
    /// is locked. macOS has no equivalent, and the tests run there.
    private func protect(_ url: URL) {
        #if os(iOS)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: url.path
        )
        #endif
    }

    private func fileCount(in directory: URL) -> Int {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return 0
        }
        return names.filter { $0 != "manifest.json" }.count
    }
}

/// Removes evidence whose payment has gone. Runs once at launch.
///
/// The deletion hooks remove evidence when a movement is deleted, but a payment can also disappear
/// without passing through them: an archive restore brings a record set from another device and
/// carries no files, and an older build knew nothing about evidence at all. The sweep is what makes
/// "deleted with the payment" true anyway, and it fails safe: if the movements cannot be read, it
/// deletes nothing.
enum PaymentEvidenceSweeper {
    @MainActor
    @discardableResult
    static func sweep(in context: ModelContext, store: PaymentEvidenceStore = PaymentEvidenceStore()) -> Int {
        guard let movements = try? context.fetch(FetchDescriptor<TransactionRecord>()) else { return 0 }
        return (try? store.sweepOrphans(keeping: Set(movements.map(\.id)))) ?? 0
    }
}
