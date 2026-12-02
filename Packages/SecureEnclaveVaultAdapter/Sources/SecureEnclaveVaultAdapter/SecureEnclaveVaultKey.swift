import CryptoKit
import Foundation
import LocalAuthentication
import SmaltiCore

/// The vault's key (spec F11): a P-256 key inside the Secure Enclave, usable only after Touch ID or the Mac's
/// password (`.userPresence`, so a change of fingerprints does not lose the vault). Its blob lives in `key.se`; it
/// only works on this Mac. Wrapping needs only the public key; unwrapping asks the system, off the main thread.
@MainActor
public final class SecureEnclaveVaultKey: VaultKey {
    private let blobFile: URL
    private let isEphemeral: Bool
    private var cachedPublicKey: P256.KeyAgreement.PublicKey?

    /// `ephemeral` keeps the key in memory only (adapter tests): nothing is written.
    public init(blobFile: URL, ephemeral: Bool = false) {
        self.blobFile = blobFile
        isEphemeral = ephemeral
    }

    public nonisolated static var isAvailable: Bool { SecureEnclave.isAvailable }

    public func newDataKey() throws(VaultError) -> (key: [UInt8], wrapped: [UInt8]) {
        let data = EnvelopeCipher.randomDataKey()
        return (data, try EnvelopeCipher.wrap(data, for: try publicKey()))
    }

    public func unwrap(_ wrapped: [UInt8], reason: String) async throws(VaultError) -> [UInt8] {
        let ephemeral = try EnvelopeCipher.ephemeralKey(of: wrapped)
        guard let blob = try PrivateFile.read(blobFile) else { throw .tampered }
        let outcome = await Task.detached { () -> Result<[UInt8], VaultError> in
            let context = LAContext()
            context.localizedReason = reason
            do {
                let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(
                    dataRepresentation: Data(blob), authenticationContext: context)
                let secret = try key.sharedSecretFromKeyAgreement(with: ephemeral)
                return .success(try EnvelopeCipher.open(wrapped, secret: secret))
            } catch let error as VaultError {
                return .failure(error)
            } catch {
                return .failure(Self.translate(error))
            }
        }.value
        return try outcome.get()
    }

    /// Creates a Secure Enclave key that is never stored (adapter tests).
    nonisolated static func makeEphemeralBlob() throws(VaultError) -> [UInt8] {
        Array(try makeKey().dataRepresentation)
    }

    nonisolated static func publicKey(ofBlob blob: [UInt8]) throws(VaultError) -> [UInt8] {
        do {
            return Array(
                try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: Data(blob)).publicKey
                    .x963Representation)
        } catch {
            throw .tampered
        }
    }

    private func publicKey() throws(VaultError) -> P256.KeyAgreement.PublicKey {
        if let cachedPublicKey { return cachedPublicKey }
        let key: SecureEnclave.P256.KeyAgreement.PrivateKey
        if !isEphemeral, let blob = try PrivateFile.read(blobFile) {
            do { key = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: Data(blob)) } catch {
                throw .tampered
            }
        } else {
            key = try Self.makeKey()
            if !isEphemeral { try PrivateFile.write(Array(key.dataRepresentation), to: blobFile) }
        }
        cachedPublicKey = key.publicKey
        return key.publicKey
    }

    private nonisolated static func makeKey() throws(VaultError) -> SecureEnclave.P256.KeyAgreement.PrivateKey {
        var failure: Unmanaged<CFError>?
        guard
            let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .userPresence], &failure)
        else {
            throw .unreadable(operation: "create vault key", cause: String(describing: failure?.takeRetainedValue()))
        }
        do { return try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access) } catch {
            throw .unreadable(operation: "create vault key", cause: String(describing: error))
        }
    }

    private nonisolated static func translate(_ error: any Error) -> VaultError {
        let nsError = error as NSError
        guard nsError.domain == LAErrorDomain else {
            return .unreadable(operation: "unwrap vault key", cause: String(describing: error))
        }
        // Any LocalAuthentication failure (cancel, fallback, lockout) means the user did not let the vault open.
        return .cancelled
    }
}
