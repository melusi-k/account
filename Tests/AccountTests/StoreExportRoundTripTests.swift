import Foundation
import Testing
@testable import Account

/// The store export is what gets a failing store off the phone, so the archive has to be proven to
/// round-trip rather than assumed to: a writer that only ever writes bytes is not evidence that
/// anything can read them back.
///
/// The test writes a store and both sidecars with known bytes, exports them, reads the archive back
/// through `ZipArchive.read` (which parses the central directory and each local header itself and
/// checks every entry's CRC), and compares each extracted file byte for byte against the file that
/// went in.
@MainActor
struct StoreExportRoundTripTests {
    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "store-export-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Deterministic bytes with every value a byte can take, so a truncation or an offset error
    /// cannot pass by accident.
    private func sampleBytes(count: Int, seed: UInt8) -> Data {
        var bytes = Data(count: count)
        for index in 0..<count {
            bytes[index] = UInt8((index &* 31 &+ Int(seed)) & 0xff)
        }
        return bytes
    }

    @Test func theExportedArchiveReturnsEveryFileByteForByte() throws {
        let source = try temporaryDirectory()
        let destination = try temporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: destination)
        }

        let storeURL = source.appending(path: "default.store")
        let files: [String: Data] = [
            "default.store": sampleBytes(count: 40_000, seed: 3),
            "default.store-wal": sampleBytes(count: 4_096, seed: 17),
            "default.store-shm": sampleBytes(count: 32_768, seed: 29)
        ]
        for (name, data) in files {
            try data.write(to: source.appending(path: name))
        }

        let archive = try StoreDiagnostics.exportStore(at: storeURL, into: destination)
        #expect(FileManager.default.fileExists(atPath: archive.path()))

        let entries = try ZipArchive.read(from: archive)
        let byName = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0.data) })
        for (name, expected) in files {
            let extracted = try #require(byName[name], "the archive is missing \(name)")
            #expect(extracted == expected, "\(name) did not survive the export")
            #expect(extracted.count == expected.count)
        }
        let diagnostics = try #require(byName["diagnostics.txt"], "the archive carries the diagnostics text")
        #expect(!diagnostics.isEmpty)
    }

    @Test func anArchiveWithNoStoreToExportIsRefused() throws {
        let source = try temporaryDirectory()
        let destination = try temporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: destination)
        }
        let storeURL = source.appending(path: "default.store")
        #expect(throws: StoreDiagnosticsError.self) {
            try StoreDiagnostics.exportStore(at: storeURL, into: destination)
        }
    }
}
