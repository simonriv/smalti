import CryptoKit
import Foundation
import SmaltiCore

/// The vault's key without the Secure Enclave, for tests and `-SmaltiVaultSoftwareKey` (Debug only): a P-256 key in
/// a private file and a stand-in for Touch ID (`authorize`). Same envelope as `SecureEnclaveVaultKey`.
@MainActor
public final class SoftwareVaultKey: VaultKey {
    private let keyFile: URL
    private let authorize: @Sendable (String) async -> Bool

    public init(keyFile: URL, authorize: @escaping @Sendable (String) async -> Bool) {
        self.keyFile = keyFile
        self.authorize = authorize
    }

    public func newDataKey() throws(VaultError) -> (key: [UInt8], wrapped: [UInt8]) {
        let data = EnvelopeCipher.randomDataKey()
        return (data, try EnvelopeCipher.wrap(data, for: try privateKey().publicKey))
    }

    public func unwrap(_ wrapped: [UInt8], reason: String) async throws(VaultError) -> [UInt8] {
        let ephemeral = try EnvelopeCipher.ephemeralKey(of: wrapped)
        guard await authorize(reason) else { throw .cancelled }
        let secret: SharedSecret
        do { secret = try privateKey().sharedSecretFromKeyAgreement(with: ephemeral) } catch {
            throw .tampered
        }
        return try EnvelopeCipher.open(wrapped, secret: secret)
    }

    private func privateKey() throws(VaultError) -> P256.KeyAgreement.PrivateKey {
        if let raw = try PrivateFile.read(keyFile) {
            do { return try P256.KeyAgreement.PrivateKey(rawRepresentation: raw) } catch { throw .tampered }
        }
        let key = P256.KeyAgreement.PrivateKey()
        try PrivateFile.write(Array(key.rawRepresentation), to: keyFile)
        return key
    }
}
