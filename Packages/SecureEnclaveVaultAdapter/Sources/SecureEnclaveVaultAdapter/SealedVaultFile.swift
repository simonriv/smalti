import CryptoKit
import Foundation
import SmaltiCore

/// The vault on disk (spec F11): `vault.sealed` in a `0700` folder, `0600`, written atomically. Layout: magic
/// `SMALTIV1` ‖ wrapped-key length (UInt32, big endian) ‖ wrapped key ‖ AES-GCM combined box of the vault's JSON,
/// authenticated with the wrapped key so the two cannot be swapped.
@MainActor
public final class SealedVaultFile: VaultStore {
    private static let magic = Array("SMALTIV1".utf8)
    private let file: URL

    public init(directory: URL) {
        file = directory.appending(path: "vault.sealed")
    }

    public func wrappedKey() throws(VaultError) -> [UInt8]? {
        guard let bytes = try PrivateFile.read(file) else { return nil }
        return try Self.parts(of: bytes).wrapped
    }

    public func read(with key: [UInt8]) throws(VaultError) -> Vault {
        guard let bytes = try PrivateFile.read(file) else { return .empty }
        let (wrapped, sealed) = try Self.parts(of: bytes)
        let json: Data
        do {
            json = try AES.GCM.open(
                AES.GCM.SealedBox(combined: Data(sealed)), using: SymmetricKey(data: key),
                authenticating: Data(wrapped))
        } catch {
            throw .tampered
        }
        do { return try JSONDecoder().decode(Vault.self, from: json) } catch { throw .tampered }
    }

    public func write(_ vault: Vault, wrappedKey: [UInt8], with key: [UInt8]) throws(VaultError) {
        let sealed: [UInt8]
        do {
            let json = try JSONEncoder().encode(vault)
            let box = try AES.GCM.seal(json, using: SymmetricKey(data: key), authenticating: Data(wrappedKey))
            guard let combined = box.combined else { throw VaultError.tampered }
            sealed = Array(combined)
        } catch {
            throw .unreadable(operation: "seal vault", cause: String(describing: error))
        }
        let length = UInt32(wrappedKey.count).bigEndian
        let header = withUnsafeBytes(of: length) { Array($0) }
        try PrivateFile.write(Self.magic + header + wrappedKey + sealed, to: file)
    }

    private static func parts(of bytes: [UInt8]) throws(VaultError) -> (wrapped: [UInt8], sealed: [UInt8]) {
        let start = magic.count + 4
        guard bytes.count > start, Array(bytes[..<magic.count]) == magic else { throw .tampered }
        let length = bytes[magic.count..<start].reduce(0) { $0 << 8 | Int($1) }
        guard bytes.count > start + length else { throw .tampered }
        return (Array(bytes[start..<(start + length)]), Array(bytes[(start + length)...]))
    }
}
