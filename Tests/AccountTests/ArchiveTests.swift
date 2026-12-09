import Foundation
import SwiftData
import Testing
@testable import Account

struct ArchiveTests {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func samplePayload() -> ArchivePayload {
        let category = ArchiveCategory(CategoryRecord(
            id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!,
            kindRawValue: "custom", name: "Home", createdAt: t0, updatedAt: t0
        ))
        let commitment = ArchiveCommitment(CommitmentRecord(
            id: UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!,
            name: "Rent", categoryID: category.id, kindRawValue: "recurring",
            amountCanonical: "1200.50", currencyCode: "USD", note: "secret-note-text",
            createdAt: t0, updatedAt: t0
        ))
        return ArchivePayload(
            createdAt: t0, appVersion: "0.1.0", schemaVersion: "1.0.0",
            settings: ArchiveSettings(accountingDay: 5, primaryCurrencyCode: "EUR"),
            categories: [category], commitments: [commitment], pauseIntervals: [],
            workingAccounts: [], workingEntries: [], completedSnapshots: [],
            completedEntries: [], amendmentEvents: []
        )
    }

    // MARK: Codec

    @Test func roundTripPreservesEveryField() throws {
        let payload = samplePayload()
        let decoded = try ArchiveCodec.decode(try ArchiveCodec.encode(payload))
        #expect(decoded == payload)
        #expect(decoded.counts.commitments == 1)
    }

    @Test func encodingIsDeterministic() throws {
        let payload = samplePayload()
        #expect(try ArchiveCodec.encode(payload) == ArchiveCodec.encode(payload))
    }

    @Test func editedPayloadFailsTheChecksum() throws {
        let data = try ArchiveCodec.encode(samplePayload())
        let text = try #require(String(data: data, encoding: .utf8))
        let edited = text.replacingOccurrences(of: "1200.50", with: "9999.99")
        #expect(edited != text)
        #expect(throws: ArchiveError.checksumMismatch) {
            try ArchiveCodec.decode(Data(edited.utf8))
        }
    }

    @Test func futureFormatVersionIsRejectedByName() throws {
        let data = try ArchiveCodec.encode(samplePayload())
        let text = try #require(String(data: data, encoding: .utf8))
        let future = ArchiveCodec.currentFormatVersion + 1
        let edited = text.replacingOccurrences(
            of: "\"formatVersion\":\(ArchiveCodec.currentFormatVersion)",
            with: "\"formatVersion\":\(future)"
        )
        #expect(edited != text)
        #expect(throws: ArchiveError.unsupportedFormatVersion(future)) {
            try ArchiveCodec.decode(Data(edited.utf8))
        }
    }

    /// Format 2 added the FIN-04 financial categories. A format 1 file still decodes: the version
    /// check accepts every format up to the current one.
    @Test func olderFormatVersionIsStillRead() throws {
        let payload = samplePayload()
        let data = try ArchiveCodec.encode(payload)
        let text = try #require(String(data: data, encoding: .utf8))
        let downgraded = text.replacingOccurrences(
            of: "\"formatVersion\":\(ArchiveCodec.currentFormatVersion)",
            with: "\"formatVersion\":1"
        )
        #expect(downgraded != text)
        #expect(try ArchiveCodec.decode(Data(downgraded.utf8)) == payload)
    }

    @Test func garbageIsMalformed() {
        #expect(throws: ArchiveError.malformed) { try ArchiveCodec.decode(Data("nope".utf8)) }
        #expect(throws: ArchiveError.malformed) { try ArchiveCodec.decode(Data("{\"format\":\"other\"}".utf8)) }
    }

    @Test func brokenReferenceIsReported() throws {
        var payload = samplePayload()
        payload.commitments[0].categoryID = UUID()
        let data = try ArchiveCodec.encode(payload)
        do {
            _ = try ArchiveCodec.decode(data)
            Issue.record("expected an integrity error")
        } catch ArchiveError.integrity(let problems) {
            #expect(problems.count == 1)
            #expect(problems[0].contains("missing category"))
        }
    }

    @Test func duplicateIDsAreReported() {
        var payload = samplePayload()
        payload.categories.append(payload.categories[0])
        #expect(ArchiveCodec.validate(payload).contains("duplicate category id"))
    }

    @Test func soundPayloadHasNoProblems() {
        #expect(ArchiveCodec.validate(samplePayload()).isEmpty)
    }

    // MARK: Exporter

    @MainActor
    @Test func exporterReadsStoreAndSettings() throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let category = CategoryRecord(kindRawValue: "custom", name: "Fun")
        context.insert(category)
        context.insert(CommitmentRecord(name: "Gym", categoryID: category.id, kindRawValue: "recurring"))
        let working = WorkingAccountRecord(periodStartDateISO: "2026-01-01", periodEndDateISO: "2026-01-31")
        context.insert(working)
        try context.save()

        let suite = "archive-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(15, forKey: FirstLaunchSetup.accountingDayKey)
        defaults.set("ZAR", forKey: FirstLaunchSetup.primaryCurrencyCodeKey)

        let payload = try ArchiveExporter.export(from: context, defaults: defaults, now: t0)
        #expect(payload.counts.categories == 1)
        #expect(payload.counts.commitments == 1)
        #expect(payload.counts.workingAccounts == 1)
        #expect(payload.settings.accountingDay == 15)
        #expect(payload.settings.primaryCurrencyCode == "ZAR")
        #expect(payload.settings.monthEndReminderEnabled == nil)
        #expect(ArchiveCodec.validate(payload).isEmpty)
        #expect(try ArchiveCodec.decode(try ArchiveCodec.encode(payload)) == payload)
    }

    // MARK: Encryption

    private let fast = 1_000

    @Test func passphraseRoundTrip() throws {
        let plain = try ArchiveCodec.encode(samplePayload())
        let sealed = try ArchiveEncryption.seal(plain, passphrase: "correct horse", withRecoveryKey: false, iterations: fast)
        #expect(sealed.recoveryKey == nil)
        #expect(ArchiveEncryption.isEncrypted(sealed.data))
        #expect(!ArchiveEncryption.isEncrypted(plain))
        #expect(try ArchiveEncryption.open(sealed.data, passphrase: "correct horse") == plain)
    }

    @Test func ciphertextHidesTheContent() throws {
        let plain = try ArchiveCodec.encode(samplePayload())
        let sealed = try ArchiveEncryption.seal(plain, passphrase: "pw", withRecoveryKey: false, iterations: fast)
        let text = String(decoding: sealed.data, as: UTF8.self)
        #expect(!text.contains("secret-note-text"))
        #expect(!text.contains("Rent"))
    }

    @Test func wrongPassphraseIsRejected() throws {
        let sealed = try ArchiveEncryption.seal(Data("x".utf8), passphrase: "right", withRecoveryKey: false, iterations: fast)
        #expect(throws: ArchiveError.wrongPassphrase) {
            try ArchiveEncryption.open(sealed.data, passphrase: "wrong")
        }
    }

    @Test func emptyPassphraseIsRefused() {
        #expect(throws: ArchiveError.invalidKeyDerivation) {
            try ArchiveEncryption.seal(Data("x".utf8), passphrase: "", withRecoveryKey: false, iterations: fast)
        }
    }

    @Test func recoveryKeyOpensWhenPassphraseIsLost() throws {
        let plain = Data("payload".utf8)
        let sealed = try ArchiveEncryption.seal(plain, passphrase: "forgotten", withRecoveryKey: true, iterations: fast)
        let key = try #require(sealed.recoveryKey)
        #expect(key.split(separator: "-").count == 8)
        #expect(try ArchiveEncryption.open(sealed.data, recoveryKey: key) == plain)
        #expect(try ArchiveEncryption.open(sealed.data, recoveryKey: key.lowercased().replacingOccurrences(of: "-", with: " ")) == plain)
    }

    @Test func wrongOrMissingRecoveryKeyIsRejected() throws {
        let withKey = try ArchiveEncryption.seal(Data("p".utf8), passphrase: "pw", withRecoveryKey: true, iterations: fast)
        #expect(throws: ArchiveError.wrongRecoveryKey) {
            try ArchiveEncryption.open(withKey.data, recoveryKey: "AAAA-AAAA-AAAA-AAAA-AAAA-AAAA-AAAA-AAAA")
        }
        let without = try ArchiveEncryption.seal(Data("p".utf8), passphrase: "pw", withRecoveryKey: false, iterations: fast)
        #expect(throws: ArchiveError.wrongRecoveryKey) {
            try ArchiveEncryption.open(without.data, recoveryKey: "AAAA-AAAA")
        }
    }

    @Test func tamperedCiphertextIsRejected() throws {
        let sealed = try ArchiveEncryption.seal(Data("hello world".utf8), passphrase: "pw", withRecoveryKey: false, iterations: fast)
        let parsed = try JSONSerialization.jsonObject(with: sealed.data)
        var object = try #require(parsed as? [String: Any])
        let payloadText = try #require(object["payload"] as? String)
        var bytes = try #require(Data(base64Encoded: payloadText))
        bytes[bytes.count - 1] ^= 0xFF
        object["payload"] = bytes.base64EncodedString()
        let tampered = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: ArchiveError.malformed) {
            try ArchiveEncryption.open(tampered, passphrase: "pw")
        }
    }

    @Test func plainDataIsNotTreatedAsEncrypted() {
        #expect(throws: ArchiveError.notEncrypted) {
            try ArchiveEncryption.open(Data("{}".utf8), passphrase: "pw")
        }
    }

    @Test func sealingTwiceGivesDifferentOutput() throws {
        let one = try ArchiveEncryption.seal(Data("same".utf8), passphrase: "pw", withRecoveryKey: false, iterations: fast)
        let two = try ArchiveEncryption.seal(Data("same".utf8), passphrase: "pw", withRecoveryKey: false, iterations: fast)
        #expect(one.data != two.data)
    }

    @Test func base32MatchesRFC4648Vectors() {
        #expect(Base32.encode(Data("foobar".utf8)) == "MZXW6YTBOI")
        #expect(Base32.decode("mzxw-6ytb oi") == Data("foobar".utf8))
        #expect(Base32.decode("!!!") == nil)
    }

    @Test func fullChainEncryptedArchiveRestoresPayload() throws {
        let payload = samplePayload()
        let sealed = try ArchiveEncryption.seal(
            try ArchiveCodec.encode(payload), passphrase: "pw", withRecoveryKey: true, iterations: fast
        )
        let opened = try ArchiveEncryption.open(sealed.data, passphrase: "pw")
        #expect(try ArchiveCodec.decode(opened) == payload)
    }
}

