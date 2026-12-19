import CryptoKit
import Foundation
import os
import SQLite3
import SwiftData

/// What the app can say about a store that will not open.
///
/// A store that fails to open is the one failure the user cannot work around, and the recovery
/// screen used to show only `localizedDescription`, which for a schema mismatch says nothing useful.
/// This gathers the facts that decide the case: the real error with its domain, code and every
/// underlying error, the files on disk with their sizes and modification times, the version the app
/// expects, and the version hashes the store itself recorded. It also exports the store with its
/// `-wal` and `-shm` so the failing store can be examined and used as a migration fixture.
enum StoreDiagnostics {
    private static let subsystem = "com.melusi.account"
    private static let logger = Logger(subsystem: subsystem, category: "store")

    /// The store SwiftData opens when no configuration names another one.
    static var defaultStoreURL: URL {
        URL.applicationSupportDirectory.appending(path: "default.store")
    }

    /// The store and its write-ahead log sidecars, in the order a reader needs them.
    static func sidecarURLs(for storeURL: URL) -> [URL] {
        [
            storeURL,
            URL(filePath: fileSystemPath(storeURL) + "-wal"),
            URL(filePath: fileSystemPath(storeURL) + "-shm")
        ]
    }

    /// A URL's path as the filesystem spells it.
    ///
    /// `URL.path()` keeps percent encoding, so a path with a space in it, as `Application Support`
    /// always has, comes back as `Application%20Support`. Every existence check and every attribute
    /// read against that string fails, which is why the recovery screen reported the store and both
    /// sidecars as "absent" on a phone whose store was there all along. Nothing was missing; the
    /// diagnostic was looking at a path that does not exist.
    private static func fileSystemPath(_ url: URL) -> String {
        url.path(percentEncoded: false)
    }

    // MARK: - Facts

    /// One file's presence, size and modification time, as the recovery screen reports it.
    struct FileFacts: Sendable {
        var path: String
        var exists: Bool
        var byteCount: Int64?
        var modified: String?

        var line: String {
            guard exists else { return "\(path): absent" }
            let size = byteCount.map { "\($0) bytes" } ?? "size unknown"
            let when = modified ?? "mtime unknown"
            return "\(path): \(size), modified \(when)"
        }
    }

    static func facts(for url: URL, fileManager: FileManager = .default) -> FileFacts {
        var facts = FileFacts(path: fileSystemPath(url), exists: false, byteCount: nil, modified: nil)
        guard fileManager.fileExists(atPath: fileSystemPath(url)) else { return facts }
        facts.exists = true
        if let attributes = try? fileManager.attributesOfItem(atPath: fileSystemPath(url)) {
            facts.byteCount = (attributes[.size] as? NSNumber)?.int64Value
            if let date = attributes[.modificationDate] as? Date {
                facts.modified = Self.timestampFormatter.string(from: date)
            }
        }
        return facts
    }

    /// The version identifier the running build expects, as text.
    static var expectedVersion: String {
        String(describing: AccountCurrentSchema.versionIdentifier)
    }

    /// Every version the plan knows, in order.
    static var plannedVersions: [String] {
        AccountMigrationPlan.schemas.map { String(describing: $0.versionIdentifier) }
    }

    /// The metadata a store records about the schema that wrote it, read straight out of its SQLite
    /// header table. `nil` when the file is absent, is not a SQLite store, or carries no metadata.
    ///
    /// The interesting keys are `NSStoreModelVersionHashes` (one hash per entity) and
    /// `NSStoreModelVersionIdentifiers` (the versions the writer claimed). A store whose hashes
    /// match no version in the plan is the failure this exists to name.
    static func recordedMetadata(at storeURL: URL) -> [String: Any]? {
        guard FileManager.default.fileExists(atPath: fileSystemPath(storeURL)) else { return nil }
        if let metadata = readMetadata(
            path: fileSystemPath(storeURL),
            flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        ) {
            return metadata
        }
        // A store in write-ahead-log mode that was copied without its `-wal` and `-shm` beside it
        // cannot always be opened read-only: the connection is not allowed to create the
        // shared-memory file, so the open fails and this returned nil for a store that reads
        // perfectly well. Reading it as immutable asks for no sidecars and no write access at all,
        // which is what a store file nobody is writing needs. A live store takes the branch above
        // and keeps its old behaviour.
        let escaped = fileSystemPath(storeURL).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
            ?? fileSystemPath(storeURL)
        return readMetadata(
            path: "file:\(escaped)?immutable=1",
            flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        )
    }

    private static func readMetadata(path: String, flags: Int32) -> [String: Any]? {
        var handle: OpaquePointer?
        defer { if handle != nil { sqlite3_close(handle) } }
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, handle != nil else {
            return nil
        }
        var statement: OpaquePointer?
        defer { if statement != nil { sqlite3_finalize(statement) } }
        guard sqlite3_prepare_v2(handle, "SELECT Z_PLIST FROM Z_METADATA LIMIT 1", -1, &statement, nil) == SQLITE_OK,
              statement != nil else {
            return nil
        }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        guard let blob = sqlite3_column_blob(statement, 0) else { return nil }
        let length = Int(sqlite3_column_bytes(statement, 0))
        guard length > 0 else { return nil }
        let data = Data(bytes: blob, count: length)
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dictionary = plist as? [String: Any] else {
            return nil
        }
        return dictionary
    }

    /// A short, stable digest of the store's recorded entity hashes: the same store always produces
    /// the same string, and two stores written by different schemas produce different ones.
    static func recordedSchemaDigest(at storeURL: URL) -> String? {
        guard let metadata = recordedMetadata(at: storeURL),
              let hashes = metadata["NSStoreModelVersionHashes"] as? [String: Data],
              !hashes.isEmpty else {
            return nil
        }
        var digest = SHA256()
        for name in hashes.keys.sorted() {
            digest.update(data: Data(name.utf8))
            digest.update(data: hashes[name] ?? Data())
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The entity hashes the store recorded, one line each, sorted by entity name.
    static func recordedEntityHashes(at storeURL: URL) -> [String] {
        guard let metadata = recordedMetadata(at: storeURL),
              let hashes = metadata["NSStoreModelVersionHashes"] as? [String: Data] else {
            return []
        }
        return hashes.keys.sorted().map { name in
            let hex = (hashes[name] ?? Data()).map { String(format: "%02x", $0) }.joined()
            return "\(name) \(hex)"
        }
    }

    // MARK: - The report

    /// Builds the diagnostics text and writes it to the log at fault level. Returns the same text so
    /// the recovery screen can show it and copy it.
    @discardableResult
    static func report(openFailure error: Error, storeURL: URL = defaultStoreURL) -> String {
        var lines: [String] = []
        lines.append("Account store could not be opened")
        lines.append("when: \(timestampFormatter.string(from: .now))")
        lines.append("expected version: \(expectedVersion)")
        lines.append("planned versions: \(plannedVersions.joined(separator: " -> "))")
        lines.append(contentsOf: errorLines(error, indent: "error: "))
        lines.append(contentsOf: storeLines(storeURL: storeURL))
        let text = lines.joined(separator: "\n")
        logger.fault("\(text, privacy: .public)")
        return text
    }

    /// The error, its NSError domain and code, and every underlying error and diagnostic the system
    /// attached. Each nested error is walked too, so a wrapped SQLite failure is not lost.
    static func errorLines(_ error: Error, indent: String) -> [String] {
        var lines: [String] = []
        var current: Error? = error
        var depth = 0
        while let subject = current, depth < 8 {
            let prefix = indent + String(repeating: "  ", count: depth)
            lines.append("\(prefix)reflecting: \(String(reflecting: subject))")
            let nsError = subject as NSError
            lines.append("\(prefix)domain: \(nsError.domain) code: \(nsError.code)")
            lines.append("\(prefix)localizedDescription: \(nsError.localizedDescription)")
            let userInfo = nsError.userInfo
            for key in userInfo.keys.sorted(by: { "\($0)" < "\($1)" }) {
                let name = "\(key)"
                if name == NSUnderlyingErrorKey as String || name == NSDebugDescriptionErrorKey as String
                    || name == NSLocalizedFailureReasonErrorKey as String
                    || name == "NSSQLiteErrorDomain" {
                    lines.append("\(prefix)\(name): \(String(reflecting: userInfo[key] ?? ""))")
                } else {
                    lines.append("\(prefix)userInfo[\(name)]: \(String(reflecting: userInfo[key] ?? ""))")
                }
            }
            current = userInfo[NSUnderlyingErrorKey] as? Error
            depth += 1
        }
        return lines
    }

    /// The files on disk and what the store itself recorded about its schema.
    static func storeLines(storeURL: URL) -> [String] {
        var lines: [String] = []
        for url in sidecarURLs(for: storeURL) {
            lines.append(facts(for: url).line)
        }
        if let digest = recordedSchemaDigest(at: storeURL) {
            lines.append("recorded schema digest: \(digest)")
        } else {
            lines.append("recorded schema digest: unavailable")
        }
        let hashes = recordedEntityHashes(at: storeURL)
        if hashes.isEmpty {
            lines.append("recorded entity hashes: unavailable")
        } else {
            lines.append("recorded entity hashes: \(hashes.count)")
            lines.append(contentsOf: hashes.map { "  \($0)" })
        }
        return lines
    }

    // MARK: - Export

    /// Copies the store and its sidecars into one zip in Documents and returns its URL. The archive
    /// is what turns a failing store into evidence, and it is also the fixture a migration test can
    /// be built from.
    @discardableResult
    static func exportStore(
        at storeURL: URL = defaultStoreURL,
        into directory: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        let destinationDirectory = try directory ?? fileManager.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let stamp = fileStampFormatter.string(from: .now)
        let zipURL = destinationDirectory.appending(path: "account-store-\(stamp).zip")
        var entries: [ZipArchive.Entry] = []
        for url in sidecarURLs(for: storeURL) {
            guard let data = try? Data(contentsOf: url) else { continue }
            entries.append(ZipArchive.Entry(name: url.lastPathComponent, data: data))
        }
        guard !entries.isEmpty else {
            throw StoreDiagnosticsError.storeMissing(path: fileSystemPath(storeURL))
        }
        let metadata = storeLines(storeURL: storeURL).joined(separator: "\n") + "\n"
        entries.append(ZipArchive.Entry(name: "diagnostics.txt", data: Data(metadata.utf8)))
        try ZipArchive.write(entries: entries, to: zipURL)
        return zipURL
    }

    // MARK: - Formatting

    static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return formatter
    }()

    private static let fileStampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()
}

enum StoreDiagnosticsError: Error, CustomStringConvertible {
    case storeMissing(path: String)

    var description: String {
        switch self {
        case .storeMissing(let path):
            return "There is no store at \(path) to export."
        }
    }
}

/// A minimal store-only ZIP writer: enough for a store and its two sidecars, with no dependency and
/// no compression, so the bytes are exactly what is on disk.
enum ZipArchive {
    struct Entry {
        var name: String
        var data: Data
    }

    enum ZipError: Error, CustomStringConvertible {
        case nameTooLong(String)
        case archiveTooLarge
        case notAnArchive
        case corruptEntry(String)

        var description: String {
            switch self {
            case .nameTooLong(let name): return "The entry name \(name) is too long for this archive."
            case .archiveTooLarge: return "The archive would be larger than 4 GB."
            case .notAnArchive: return "The file is not a readable archive."
            case .corruptEntry(let name): return "The entry \(name) does not match its recorded checksum."
            }
        }
    }

    /// Writes `entries` as an uncompressed ZIP file at `url`.
    static func write(entries: [Entry], to url: URL) throws {
        var body = Data()
        var central = Data()
        for entry in entries {
            let nameBytes = Data(entry.name.utf8)
            guard nameBytes.count < Int(UInt16.max) else { throw ZipError.nameTooLong(entry.name) }
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)
            let offset = UInt32(body.count)
            guard body.count <= Int(UInt32.max) else { throw ZipError.archiveTooLarge }

            var local = Data()
            local.append(uint32: 0x0403_4b50)
            local.append(uint16: 20)
            local.append(uint16: 0)
            local.append(uint16: 0)
            local.append(uint16: 0)
            local.append(uint16: 0)
            local.append(uint32: crc)
            local.append(uint32: size)
            local.append(uint32: size)
            local.append(uint16: UInt16(nameBytes.count))
            local.append(uint16: 0)
            local.append(nameBytes)
            local.append(entry.data)
            body.append(local)

            central.append(uint32: 0x0201_4b50)
            central.append(uint16: 20)
            central.append(uint16: 20)
            central.append(uint16: 0)
            central.append(uint16: 0)
            central.append(uint16: 0)
            central.append(uint16: 0)
            central.append(uint32: crc)
            central.append(uint32: size)
            central.append(uint32: size)
            central.append(uint16: UInt16(nameBytes.count))
            central.append(uint16: 0)
            central.append(uint16: 0)
            central.append(uint16: 0)
            central.append(uint16: 0)
            central.append(uint32: 0)
            central.append(uint32: offset)
            central.append(nameBytes)
        }
        let centralOffset = UInt32(body.count)
        body.append(central)
        body.append(uint32: 0x0605_4b50)
        body.append(uint16: 0)
        body.append(uint16: 0)
        body.append(uint16: UInt16(entries.count))
        body.append(uint16: UInt16(entries.count))
        body.append(uint32: UInt32(central.count))
        body.append(uint32: centralOffset)
        body.append(uint16: 0)
        try body.write(to: url, options: .atomic)
    }

    /// Reads an archive this writer produced, so a test can prove the bytes survive the round trip.
    /// The reader parses the central directory and each local header on its own terms rather than
    /// trusting the writer's offsets, and it checks every entry's CRC before returning it.
    static func read(from url: URL) throws -> [Entry] {
        let data = try Data(contentsOf: url)
        let eocdSignature: UInt32 = 0x0605_4b50
        guard data.count >= 22 else { throw ZipError.notAnArchive }
        var eocd: Int?
        var index = data.count - 22
        while index >= 0 {
            if data.readUInt32(at: index) == eocdSignature {
                eocd = index
                break
            }
            index -= 1
        }
        guard let eocd else { throw ZipError.notAnArchive }
        let entryCount = Int(data.readUInt16(at: eocd + 10))
        let centralOffset = Int(data.readUInt32(at: eocd + 16))
        var entries: [Entry] = []
        var cursor = centralOffset
        for _ in 0..<entryCount {
            guard cursor + 46 <= data.count, data.readUInt32(at: cursor) == 0x0201_4b50 else {
                throw ZipError.notAnArchive
            }
            let crc = data.readUInt32(at: cursor + 16)
            let size = Int(data.readUInt32(at: cursor + 24))
            let nameLength = Int(data.readUInt16(at: cursor + 28))
            let extraLength = Int(data.readUInt16(at: cursor + 30))
            let commentLength = Int(data.readUInt16(at: cursor + 32))
            let localOffset = Int(data.readUInt32(at: cursor + 42))
            let nameData = data.subdata(in: (cursor + 46)..<(cursor + 46 + nameLength))
            guard let name = String(data: nameData, encoding: .utf8) else { throw ZipError.notAnArchive }
            guard localOffset + 30 <= data.count, data.readUInt32(at: localOffset) == 0x0403_4b50 else {
                throw ZipError.notAnArchive
            }
            let localNameLength = Int(data.readUInt16(at: localOffset + 26))
            let localExtraLength = Int(data.readUInt16(at: localOffset + 28))
            let start = localOffset + 30 + localNameLength + localExtraLength
            guard start + size <= data.count else { throw ZipError.notAnArchive }
            let payload = data.subdata(in: start..<(start + size))
            guard crc32(payload) == crc else { throw ZipError.corruptEntry(name) }
            entries.append(Entry(name: name, data: payload))
            cursor += 46 + nameLength + extraLength + commentLength
        }
        return entries
    }

    static func crc32(_ data: Data) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for index in 0..<256 {
            var value = UInt32(index)
            for _ in 0..<8 {
                value = (value & 1) == 1 ? (0xedb8_8320 ^ (value >> 1)) : (value >> 1)
            }
            table[index] = value
        }
        var crc: UInt32 = 0xffff_ffff
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xff)] ^ (crc >> 8)
        }
        return crc ^ 0xffff_ffff
    }
}

private extension Data {
    mutating func append(uint16 value: UInt16) {
        append(UInt8(value & 0xff))
        append(UInt8((value >> 8) & 0xff))
    }

    mutating func append(uint32 value: UInt32) {
        append(UInt8(value & 0xff))
        append(UInt8((value >> 8) & 0xff))
        append(UInt8((value >> 16) & 0xff))
        append(UInt8((value >> 24) & 0xff))
    }
}

extension Data {
    func readUInt16(at offset: Int) -> UInt16 {
        guard offset + 2 <= count else { return 0 }
        let start = startIndex + offset
        return UInt16(self[start]) | (UInt16(self[start + 1]) << 8)
    }

    func readUInt32(at offset: Int) -> UInt32 {
        guard offset + 4 <= count else { return 0 }
        let start = startIndex + offset
        return UInt32(self[start])
            | (UInt32(self[start + 1]) << 8)
            | (UInt32(self[start + 2]) << 16)
            | (UInt32(self[start + 3]) << 24)
    }
}
