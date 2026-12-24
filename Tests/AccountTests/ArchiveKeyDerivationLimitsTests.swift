import Foundation
import Testing
@testable import Account

/// #387: what a backup file is allowed to ask of the app, and what a passphrase has to be.
///
/// The iteration count is read from the file's own header, so it is attacker-controlled input. A
/// ceiling is what keeps a crafted file from spending the app's time before it has read a single
/// record, and the shortest passphrase rule is what stops the app wrapping a backup in something a
/// person could guess.
@MainActor
struct ArchiveKeyDerivationLimitsTests {
    private let payload = Data("an archive payload".utf8)

    /// A container shaped like the app's own, with the iteration count the caller chooses. Built by
    /// hand because the point is a header this app would never write.
    private func craftedContainer(iterations: Int) throws -> Data {
        let json: [String: Any] = [
            "format": ArchiveEncryption.format,
            "formatVersion": ArchiveEncryption.currentFormatVersion,
            "passphraseWrap": [
                "salt": Data(repeating: 7, count: 16).base64EncodedString(),
                "iterations": iterations,
                "box": Data(repeating: 9, count: 48).base64EncodedString()
            ],
            "payload": Data(repeating: 3, count: 32).base64EncodedString()
        ]
        return try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
    }

    @Test("A header asking for ten million iterations is refused, and refused without doing the work")
    func anExtremeIterationCountIsRefusedQuickly() throws {
        let data = try craftedContainer(iterations: 10_000_000)
        let started = Date()
        #expect(throws: ArchiveError.invalidKeyDerivation) {
            try ArchiveEncryption.open(data, passphrase: "correct horse battery")
        }
        // The refusal has to happen before the derivation, not after it: a minute of work followed by
        // a clean error is still the freeze the ceiling exists to prevent.
        #expect(Date().timeIntervalSince(started) < 1.0, "The refusal took long enough to have done the work first")
    }

    @Test("A header above the ceiling is refused, and one at the ceiling is not")
    func theCeilingIsTheBoundary() throws {
        let over = try craftedContainer(iterations: ArchiveEncryption.maximumIterations + 1)
        #expect(throws: ArchiveError.invalidKeyDerivation) {
            try ArchiveEncryption.open(over, passphrase: "correct horse battery")
        }
        // At the ceiling the count is allowed, so the failure is the passphrase rather than the header:
        // the bound is a limit on work, not a ban on the value.
        let atCeiling = try craftedContainer(iterations: ArchiveEncryption.maximumIterations)
        #expect(throws: ArchiveError.wrongPassphrase) {
            try ArchiveEncryption.open(atCeiling, passphrase: "correct horse battery")
        }
    }

    @Test("An archive written with the default six hundred thousand iterations still opens")
    func theDefaultArchiveStillOpens() throws {
        let passphrase = "correct horse battery"
        let sealed = try ArchiveEncryption.seal(
            payload,
            passphrase: passphrase,
            withRecoveryKey: false,
            iterations: ArchiveEncryption.defaultIterations
        )
        #expect(ArchiveEncryption.defaultIterations == 600_000)
        #expect(try ArchiveEncryption.open(sealed.data, passphrase: passphrase) == payload)
    }

    @Test("A passphrase shorter than ten characters is refused on export, and the form says why")
    func aShortPassphraseIsRefused() {
        #expect(ArchiveEncryption.passphraseProblem("pw") != nil)
        #expect(ArchiveEncryption.passphraseProblem("123456789") != nil, "nine characters is still short")
        #expect(ArchiveEncryption.passphraseProblem("1234567890") == nil)
        #expect(ArchiveEncryption.passphraseProblem("correct horse") == nil)

        var form = CreateBackupForm()
        form.passphrase = "short"
        form.confirmPassphrase = "short"
        form.acknowledgedLossRisk = true
        #expect(form.canCreate == false)
        #expect(form.passphraseProblem != nil)

        form.passphrase = "correct horse battery"
        form.confirmPassphrase = "correct horse battery"
        #expect(form.canCreate)
        #expect(form.passphraseProblem == nil)
    }

    @Test("Turning encryption off is still allowed with no passphrase at all")
    func unencryptedNeedsNoPassphrase() {
        var form = CreateBackupForm()
        form.useEncryption = false
        #expect(form.canCreate)
        #expect(form.passphraseProblem == nil)
    }
}
