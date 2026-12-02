import CommonCrypto
import CryptoKit
import Foundation
import SmaltiCore

/// The recovery copy's cipher (spec F11): PBKDF2-HMAC-SHA256 with 600,000 iterations turns the passphrase into an
/// AES-GCM key. Layout: magic `SMALTIRC1` ‖ salt (16) ‖ iterations (UInt32, big endian) ‖ AES-GCM combined box of
/// the vault's JSON.
public struct PassphraseRecovery: RecoveryCipher {
    public static let iterations: UInt32 = 600_000
    private static let magic = Array("SMALTIRC1".utf8)
    private static let saltLength = 16

    public init() {}

    public func seal(_ vault: Vault, passphrase: String) throws(VaultError) -> [UInt8] {
        let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Array($0) }
        do {
            let json = try JSONEncoder().encode(vault)
            let key = try Self.derive(passphrase, salt: salt, iterations: Self.iterations)
            guard let combined = try AES.GCM.seal(json, using: key).combined else { throw VaultError.tampered }
            let count = withUnsafeBytes(of: Self.iterations.bigEndian) { Array($0) }
            return Self.magic + salt + count + Array(combined)
        } catch {
            throw .unreadable(operation: "seal recovery copy", cause: String(describing: error))
        }
    }

    public func open(_ bytes: [UInt8], passphrase: String) throws(VaultError) -> Vault {
        let saltStart = Self.magic.count
        let countStart = saltStart + Self.saltLength
        let boxStart = countStart + 4
        guard bytes.count > boxStart, Array(bytes[..<saltStart]) == Self.magic else { throw .tampered }
        let iterations = bytes[countStart..<boxStart].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let key = try Self.derive(passphrase, salt: Array(bytes[saltStart..<countStart]), iterations: iterations)
        let json: Data
        do {
            json = try AES.GCM.open(AES.GCM.SealedBox(combined: Data(bytes[boxStart...])), using: key)
        } catch {
            throw .wrongPassphrase
        }
        do { return try JSONDecoder().decode(Vault.self, from: json) } catch { throw .tampered }
    }

    private static func derive(_ passphrase: String, salt: [UInt8], iterations: UInt32) throws(VaultError)
        -> SymmetricKey
    {
        var derived = [UInt8](repeating: 0, count: 32)
        let password = Array(passphrase.utf8)
        let status = password.withUnsafeBufferPointer { passwordBuffer in
            passwordBuffer.withMemoryRebound(to: CChar.self) { characters in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2), characters.baseAddress, characters.count, salt, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iterations, &derived, derived.count)
            }
        }
        guard status == kCCSuccess else {
            throw .unreadable(operation: "derive recovery key", cause: "CommonCrypto status \(status)")
        }
        return SymmetricKey(data: derived)
    }
}

/// The masker's fingerprints (spec F11): HMAC-SHA256 with a random key that lives only in this instance.
public struct HMACFingerprints: SecretFingerprints {
    private let key = SymmetricKey(size: .bits256)

    public init() {}

    public func fingerprint(_ bytes: ArraySlice<UInt8>) -> [UInt8] {
        Array(HMAC<SHA256>.authenticationCode(for: Data(bytes), using: key))
    }
}
