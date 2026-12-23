import CommonCrypto
import CryptoKit
import Foundation

/// Optional archive encryption (Decisions 28 and 32). A random data key seals the archive with
/// AES-GCM. That key is wrapped by a key derived from the passphrase (PBKDF2-HMAC-SHA256) and,
/// when asked, by a generated recovery key. Encryption is always an explicit choice: this type
/// never downgrades to plain output. A lost passphrase with no recovery key cannot be undone.
enum ArchiveEncryption {
    static let format = "account-archive-encrypted"
    static let currentFormatVersion = 1
    /// OWASP 2023 guidance for PBKDF2-HMAC-SHA256. Tests inject a smaller value.
    static let defaultIterations = 600_000
    /// The most work this app will do for a passphrase, whoever asked for it.
    ///
    /// The iteration count is read from the file's own header, so with no ceiling a crafted backup
    /// could ask for ten million rounds and freeze the app on import: a denial of service delivered
    /// as a file (#387). Two million is more than three times the default, so every archive this app
    /// has written still opens, while a header asking for more is refused before any work starts.
    static let maximumIterations = 2_000_000

    /// The shortest passphrase a new backup may be wrapped with (#387).
    ///
    /// Length is the only strength signal a phone can judge honestly. It does not score a passphrase
    /// or pretend a symbol makes a short one strong; it refuses the shortest ones and says what would
    /// be better.
    static let minimumPassphraseLength = 10

    /// What is wrong with a passphrase chosen for a new backup, or nil when it is acceptable.
    static func passphraseProblem(_ passphrase: String) -> String? {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= minimumPassphraseLength else {
            return "Use at least \(minimumPassphraseLength) characters. A longer phrase you can remember is stronger than a short one with symbols in it."
        }
        return nil
    }

    struct Sealed {
        var data: Data
        /// Shown once, only when a recovery key was requested.
        var recoveryKey: String?
    }

    private struct Wrapped: Codable {
        var salt: String?
        var iterations: Int?
        var box: String
    }

    private struct Container: Codable {
        var format: String
        var formatVersion: Int
        var passphraseWrap: Wrapped
        var recoveryWrap: Wrapped?
        var payload: String
    }

    private static let aad = Data("account-archive-v1".utf8)

    static func isEncrypted(_ data: Data) -> Bool {
        guard let container = try? JSONDecoder().decode(Container.self, from: data) else { return false }
        return container.format == format
    }

    static func seal(
        _ plaintext: Data,
        passphrase: String,
        withRecoveryKey: Bool,
        iterations: Int = defaultIterations
    ) throws -> Sealed {
        guard !passphrase.isEmpty, iterations > 0, iterations <= maximumIterations else { throw ArchiveError.invalidKeyDerivation }
        let dataKey = SymmetricKey(size: .bits256)
        let payloadBox = try AES.GCM.seal(plaintext, using: dataKey, authenticating: aad)
        guard let payloadBytes = payloadBox.combined else { throw ArchiveError.malformed }

        let salt = randomBytes(16)
        let passKey = try derive(passphrase: passphrase, salt: salt, iterations: iterations)
        let passphraseWrap = try wrap(dataKey, with: passKey, salt: salt, iterations: iterations)

        var recoveryWrap: Wrapped?
        var recoveryText: String?
        if withRecoveryKey {
            let secret = randomBytes(20)
            let text = Base32.groupedString(secret)
            recoveryText = text
            recoveryWrap = try wrap(dataKey, with: recoveryKey(from: text), salt: nil, iterations: nil)
        }
        let container = Container(
            format: format,
            formatVersion: currentFormatVersion,
            passphraseWrap: passphraseWrap,
            recoveryWrap: recoveryWrap,
            payload: payloadBytes.base64EncodedString()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return Sealed(data: try encoder.encode(container), recoveryKey: recoveryText)
    }

    static func open(_ data: Data, passphrase: String) throws -> Data {
        let container = try decodeContainer(data)
        let wrapped = container.passphraseWrap
        guard let saltText = wrapped.salt, let salt = Data(base64Encoded: saltText),
              let iterations = wrapped.iterations, iterations > 0, iterations <= maximumIterations else {
            throw ArchiveError.invalidKeyDerivation
        }
        let key = try derive(passphrase: passphrase, salt: salt, iterations: iterations)
        guard let dataKey = try? unwrap(wrapped, with: key) else { throw ArchiveError.wrongPassphrase }
        return try openPayload(container, dataKey: dataKey)
    }

    static func open(_ data: Data, recoveryKey text: String) throws -> Data {
        let container = try decodeContainer(data)
        guard let wrapped = container.recoveryWrap else { throw ArchiveError.wrongRecoveryKey }
        guard let dataKey = try? unwrap(wrapped, with: recoveryKey(from: text)) else {
            throw ArchiveError.wrongRecoveryKey
        }
        return try openPayload(container, dataKey: dataKey)
    }

    // MARK: - Internals

    private static func decodeContainer(_ data: Data) throws -> Container {
        guard let container = try? JSONDecoder().decode(Container.self, from: data),
              container.format == format else { throw ArchiveError.notEncrypted }
        guard container.formatVersion == currentFormatVersion else {
            throw ArchiveError.unsupportedFormatVersion(container.formatVersion)
        }
        return container
    }

    private static func openPayload(_ container: Container, dataKey: SymmetricKey) throws -> Data {
        guard let bytes = Data(base64Encoded: container.payload),
              let box = try? AES.GCM.SealedBox(combined: bytes),
              let plain = try? AES.GCM.open(box, using: dataKey, authenticating: aad) else {
            throw ArchiveError.malformed
        }
        return plain
    }

    private static func wrap(
        _ dataKey: SymmetricKey,
        with key: SymmetricKey,
        salt: Data?,
        iterations: Int?
    ) throws -> Wrapped {
        let keyBytes = dataKey.withUnsafeBytes { Data($0) }
        let box = try AES.GCM.seal(keyBytes, using: key, authenticating: aad)
        guard let combined = box.combined else { throw ArchiveError.malformed }
        return Wrapped(
            salt: salt?.base64EncodedString(),
            iterations: iterations,
            box: combined.base64EncodedString()
        )
    }

    private static func unwrap(_ wrapped: Wrapped, with key: SymmetricKey) throws -> SymmetricKey {
        guard let bytes = Data(base64Encoded: wrapped.box) else { throw ArchiveError.malformed }
        let box = try AES.GCM.SealedBox(combined: bytes)
        let plain = try AES.GCM.open(box, using: key, authenticating: aad)
        return SymmetricKey(data: plain)
    }

    private static func recoveryKey(from text: String) throws -> SymmetricKey {
        guard let secret = Base32.decode(text) else { throw ArchiveError.wrongRecoveryKey }
        let derived = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: secret),
            salt: Data("account-archive-recovery".utf8),
            info: Data("v1".utf8),
            outputByteCount: 32
        )
        return derived
    }

    private static func derive(passphrase: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        let normalized = passphrase.precomposedStringWithCanonicalMapping
        let saltBytes = [UInt8](salt)
        var derived = [UInt8](repeating: 0, count: 32)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            normalized, normalized.utf8.count,
            saltBytes, saltBytes.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            UInt32(iterations),
            &derived, derived.count
        )
        guard status == Int32(kCCSuccess) else { throw ArchiveError.invalidKeyDerivation }
        return SymmetricKey(data: derived)
    }

    private static func randomBytes(_ count: Int) -> Data {
        Data(SymmetricKey(size: SymmetricKeySize(bitCount: count * 8)).withUnsafeBytes { Data($0) })
    }
}

/// RFC 4648 base32, no padding. Recovery keys display as groups of four, and decoding ignores
/// dashes, spaces and case so a typed key still works.
enum Base32 {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    static func encode(_ data: Data) -> String {
        var output = ""
        var buffer = 0
        var bits = 0
        for byte in data {
            buffer = (buffer << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                output.append(alphabet[(buffer >> (bits - 5)) & 31])
                bits -= 5
            }
            buffer &= (1 << bits) - 1
        }
        if bits > 0 { output.append(alphabet[(buffer << (5 - bits)) & 31]) }
        return output
    }

    static func groupedString(_ data: Data) -> String {
        let text = Array(encode(data))
        return stride(from: 0, to: text.count, by: 4)
            .map { String(text[$0..<min($0 + 4, text.count)]) }
            .joined(separator: "-")
    }

    static func decode(_ text: String) -> Data? {
        var buffer = 0
        var bits = 0
        var output = Data()
        for character in text.uppercased() where character != "-" && character != " " {
            guard let index = alphabet.firstIndex(of: character) else { return nil }
            buffer = (buffer << 5) | index
            bits += 5
            if bits >= 8 {
                output.append(UInt8((buffer >> (bits - 8)) & 255))
                bits -= 8
                buffer &= (1 << bits) - 1
            }
        }
        return output.isEmpty ? nil : output
    }
}
