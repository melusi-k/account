import Foundation
import Testing
@testable import Account

/// The recovery screen reports what is on disk, and it has to look at the path the filesystem uses.
///
/// On the phone, that screen reported the store and both of its sidecars as "absent" while the store
/// was there all along. The diagnostic built every path with `URL.path()`, which keeps percent
/// encoding, so `Application Support` arrived as `Application%20Support` and every existence check
/// against it failed. Nothing was missing; the screen was looking at a path that cannot exist.
struct StoreDiagnosticsPathTests {
    private func directoryWithSpace() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("store path \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test func aStoreUnderAPathWithASpaceIsReportedPresent() throws {
        let directory = try directoryWithSpace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("default.store")
        try Data("store".utf8).write(to: storeURL)
        // A store that has been written to has its write-ahead log and shared memory beside it, and
        // the screen reports all three. Writing them here is what makes "nothing present is reported
        // absent" a statement about the real screen rather than about one file.
        for url in StoreDiagnostics.sidecarURLs(for: storeURL).dropFirst() {
            try Data("sidecar".utf8).write(to: url)
        }

        let facts = StoreDiagnostics.facts(for: storeURL)
        #expect(facts.exists, "a store that is on disk must never be reported absent")
        #expect(facts.byteCount == 5)
        #expect(!facts.line.hasSuffix("absent"))

        // The whole screen, not just the one file: no line may claim something is absent when it is there.
        let lines = StoreDiagnostics.storeLines(storeURL: storeURL)
        #expect(!lines.contains { $0.contains(": absent") }, "no file that exists may be reported absent")
    }

    @Test func theSidecarsTakeTheirNamesFromTheSamePath() throws {
        let directory = try directoryWithSpace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("default.store")

        let urls = StoreDiagnostics.sidecarURLs(for: storeURL)
        #expect(urls.count == 3)
        #expect(urls[1].lastPathComponent == "default.store-wal")
        #expect(urls[2].lastPathComponent == "default.store-shm")
        for url in urls.dropFirst() {
            #expect(url.deletingLastPathComponent().path(percentEncoded: false)
                    == directory.path(percentEncoded: false),
                    "a sidecar belongs beside the store, in the same directory")
        }
    }
}
