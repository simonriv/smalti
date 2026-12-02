import CryptoKit
import Foundation
import SmaltiCore

/// ECIES for the vault's data key (spec F11): an ephemeral P-256 key agrees a secret with the vault's key, HKDF-SHA256
/// turns it into an AES-GCM key and that seals the data key. Layout: version (1) ‖ ephemeral public key (65, X9.63) ‖
/// AES-GCM combined box. The same envelope serves the Secure Enclave key and the software one.
enum EnvelopeCipher {
    static let version: UInt8 = 1
    private static let publicKeyLength = 65
    private static let info = Data("smalti-vault-key-v1".utf8)

    static func wrap(_ dataKey: [UInt8], for recipient: P256.KeyAgreement.PublicKey) throws(VaultError) -> [UInt8] {
        let ephemeral = P256.KeyAgreement.PrivateKey()
        do {
            let secret = try ephemeral.sharedSecretFromKeyAgreement(with: recipient)
            let box = try AES.GCM.seal(Data(dataKey), using: symmetricKey(secret, ephemeral: ephemeral.publicKey))
            guard let combined = box.combined else { throw VaultError.tampered }
            return [version] + Array(ephemeral.publicKey.x963Representation) + Array(combined)
        } catch {
            throw .unreadable(operation: "wrap vault key", cause: String(describing: error))
        }
    }

    /// The ephemeral public key of a wrapped key, or `tampered` when the bytes are not an envelope.
    static func ephemeralKey(of wrapped: [UInt8]) throws(VaultError) -> P256.KeyAgreement.PublicKey {
        guard wrapped.count > 1 + publicKeyLength, wrapped[0] == version,
            let key = try? P256.KeyAgreement.PublicKey(x963Representation: wrapped[1...publicKeyLength])
        else { throw .tampered }
        return key
    }

    static func open(_ wrapped: [UInt8], secret: SharedSecret) throws(VaultError) -> [UInt8] {
        let ephemeral = try ephemeralKey(of: wrapped)
        do {
            let box = try AES.GCM.SealedBox(combined: Data(wrapped[(1 + publicKeyLength)...]))
            return Array(try AES.GCM.open(box, using: symmetricKey(secret, ephemeral: ephemeral)))
        } catch {
            throw .tampered
        }
    }

    private static func symmetricKey(_ secret: SharedSecret, ephemeral: P256.KeyAgreement.PublicKey) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: ephemeral.x963Representation, sharedInfo: info, outputByteCount: 32)
    }

    static func randomDataKey() -> [UInt8] {
        SymmetricKey(size: .bits256).withUnsafeBytes { Array($0) }
    }
}

/// Writes `bytes` to `file` atomically (a private temporary in the same folder, flushed to the disk with
/// `F_FULLFSYNC`, then `rename`), with `0600`, in a `0700` folder. Without the flush a power cut could keep a later
/// `.env` rewrite and lose the vault that holds its values (review 1, M9).
enum PrivateFile {
    static func write(_ bytes: [UInt8], to file: URL) throws(VaultError) {
        let folder = file.deletingLastPathComponent()
        let manager = FileManager.default
        let temporary = folder.appending(path: ".\(file.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            // On disk before the rename: a power cut after a migration must not keep the `.env`'s references and lose
            // the vault that holds their values (review 1, M9; the final review found this call missing).
            try durablyWrite(bytes, to: temporary.path)
            guard rename(temporary.path, file.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            try? manager.removeItem(at: temporary)
            throw .unreadable(operation: "write \(file.lastPathComponent)", cause: String(describing: error))
        }
    }

    private static func durablyWrite(_ bytes: [UInt8], to path: String) throws {
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        var offset = 0
        while offset < bytes.count {
            let written = bytes[offset...].withUnsafeBytes { Foundation.write(fd, $0.baseAddress, $0.count) }
            guard written > 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            offset += written
        }
        guard fcntl(fd, F_FULLFSYNC) == 0 || fsync(fd) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// `nil` when the file does not exist.
    static func read(_ file: URL) throws(VaultError) -> [UInt8]? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        do { return Array(try Data(contentsOf: file)) } catch {
            throw .unreadable(operation: "read \(file.lastPathComponent)", cause: String(describing: error))
        }
    }
}
