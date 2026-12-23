import Foundation
import UniformTypeIdentifiers

/// One file waiting in the shared inbox, as the Share Extension left it and the app finds it.
struct SharedEvidenceFile: Equatable, Sendable, Identifiable {
    /// Where the file sits inside the shared container.
    let url: URL
    /// The type it was shared as, taken from its extension.
    let contentTypeIdentifier: String
    let byteCount: Int
    /// The name the file had in the app it came from, when that app offered one.
    let originalName: String?

    var id: String { url.lastPathComponent }
}

/// The App Group inbox the Share Extension writes into and the app drains (#398).
///
/// The extension runs in its own process and cannot write into the app's Application Support
/// directory, so a shared file lands here first. The extension does one thing: it writes the
/// original bytes, unchanged, under the same file protection the app uses. What the file is for,
/// and whether it is attached to anything at all, is decided in the app.
///
/// The refusals are the in-app ones. A file is checked against PaymentEvidenceRules before it is
/// written, so a share the app would refuse is refused where the person shared it, in the same
/// words (PaymentEvidenceError.reason) rather than as a silent no-op.
struct SharedEvidenceInbox: Sendable {
    /// The App Group both the app and the extension are entitled to.
    static let appGroupIdentifier = "group.com.melusi.account"
    /// The folder inside the group that holds shared files and nothing else.
    static let directoryName = "PaymentEvidenceInbox"
    /// Separates the stored name from the name the file had where it came from.
    static let originalNameSeparator = "--"

    let root: URL

    init(root: URL = SharedEvidenceInbox.defaultRoot) {
        self.root = root
    }

    /// The shared container when the App Group is available, and a directory inside it.
    ///
    /// A build without the group still gets a usable path rather than a crash; nothing is shared in
    /// that case, and isShared says so.
    static var defaultRoot: URL {
        let container = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
            ?? URL.applicationSupportDirectory
        return container.appending(path: directoryName, directoryHint: .isDirectory)
    }

    /// True when the path really is inside the App Group, so the extension and the app both see it.
    var isShared: Bool {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier) != nil
    }

    /// Writes one file into the inbox and returns what was written.
    ///
    /// The same refusals as the in-app picker, in the same order: empty, then type, then size. A
    /// file whose bytes are already waiting is not written a second time, so sharing the same
    /// screenshot twice before the app next opens leaves one file rather than two.
    @discardableResult
    func store(
        data: Data,
        contentType: UTType,
        originalName: String?,
        now: Date = .now
    ) throws -> SharedEvidenceFile {
        guard !data.isEmpty else { throw PaymentEvidenceError.emptyFile }
        guard PaymentEvidenceRules.allows(contentType) else {
            throw PaymentEvidenceError.unsupportedType(contentType.identifier)
        }
        guard data.count <= PaymentEvidenceRules.maximumFileByteCount else {
            throw PaymentEvidenceError.fileTooLarge(data.count)
        }
        if let existing = pending().first(where: {
            $0.byteCount == data.count && (try? Data(contentsOf: $0.url)) == data
        }) {
            return existing
        }

        let fileManager = FileManager.default
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        protect(root)

        let extensionName = contentType.preferredFilenameExtension ?? "dat"
        let storedName = Self.storedName(
            extensionName: extensionName,
            originalName: originalName,
            now: now
        )
        let url = root.appending(path: storedName)
        try data.write(to: url, options: .completeFileProtection)
        protect(url)

        return SharedEvidenceFile(
            url: url,
            contentTypeIdentifier: contentType.identifier,
            byteCount: data.count,
            originalName: originalName
        )
    }

    /// Everything waiting, oldest name first. A file whose type is not one evidence can hold is not
    /// returned, and is not deleted either: the app decides, and a file it did not write is not its
    /// to remove silently.
    func pending() -> [SharedEvidenceFile] {
        let fileManager = FileManager.default
        guard let names = try? fileManager.contentsOfDirectory(atPath: root.path) else { return [] }
        return names.sorted().compactMap { name in
            let url = root.appending(path: name)
            guard let contentType = Self.contentType(forStoredName: name) else { return nil }
            guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize), size > 0 else {
                return nil
            }
            return SharedEvidenceFile(
                url: url,
                contentTypeIdentifier: contentType.identifier,
                byteCount: size,
                originalName: Self.originalName(forStoredName: name)
            )
        }
    }

    /// Removes one file, once the app has taken it. Idempotent: a file already gone is not an error,
    /// because two paths can race to consume the same share.
    func discard(_ file: SharedEvidenceFile) throws {
        guard FileManager.default.fileExists(atPath: file.url.path) else { return }
        try FileManager.default.removeItem(at: file.url)
    }

    /// Empties the inbox. Called when a share is abandoned, never when it succeeded.
    func removeAll() throws {
        guard FileManager.default.fileExists(atPath: root.path) else { return }
        try FileManager.default.removeItem(at: root)
    }

    // MARK: - Names

    /// A stored name that carries the original name without trusting it: no separators, bounded
    /// length, and the type taken from the extension the app will read.
    static func storedName(extensionName: String, originalName: String?, now: Date) -> String {
        let identifier = UUID().uuidString
        guard let originalName, !originalName.isEmpty else {
            return "\(identifier).\(extensionName)"
        }
        let safe = originalName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let trimmed = String(safe.prefix(80))
        return "\(identifier)\(originalNameSeparator)\(trimmed)"
    }

    /// The type a stored name claims, when evidence can hold it.
    static func contentType(forStoredName name: String) -> UTType? {
        let extensionName = (name as NSString).pathExtension
        guard !extensionName.isEmpty, let type = UTType(filenameExtension: extensionName) else {
            return nil
        }
        return PaymentEvidenceRules.allows(type) ? type : nil
    }

    /// The name the file had where it came from, when the stored name carries one.
    static func originalName(forStoredName name: String) -> String? {
        guard let range = name.range(of: originalNameSeparator) else { return nil }
        let remainder = String(name[range.upperBound...])
        let withoutExtension = (remainder as NSString).deletingPathExtension
        return withoutExtension.isEmpty ? nil : withoutExtension
    }

    // MARK: - Protection

    private func protect(_ url: URL) {
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: url.path
        )
    }
}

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
