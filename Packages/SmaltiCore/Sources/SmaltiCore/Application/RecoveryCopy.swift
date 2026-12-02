/// The recovery copy (spec F11): the Secure Enclave key never leaves the Mac, so this file, sealed with a passphrase
/// the user chooses, is how a vault survives a lost Mac or a new macOS. Restoring merges: the newer value wins.
@MainActor
public final class RecoveryCopy {
    public nonisolated static let minimumPassphraseLength = 12

    private let session: VaultSession
    private let cipher: any RecoveryCipher

    public init(session: VaultSession, cipher: any RecoveryCipher) {
        self.session = session
        self.cipher = cipher
    }

    public func export(passphrase: String, reason: String) async throws(VaultError) -> [UInt8] {
        guard passphrase.count >= Self.minimumPassphraseLength else { throw .weakPassphrase }
        return try cipher.seal(try await session.read(reason: reason), passphrase: passphrase)
    }

    /// Returns how many secrets it took. A wrong passphrase fails before the vault is opened.
    public func restore(_ bytes: [UInt8], passphrase: String, reason: String) async throws(VaultError) -> Int {
        let incoming = try cipher.open(bytes, passphrase: passphrase)
        return try await session.update(reason: reason) { $0.merge(incoming) }
    }
}
