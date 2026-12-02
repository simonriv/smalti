/// Port (F11): the key that protects the vault. In the app, a Secure Enclave key that only works after Touch ID
/// (or the Mac's password); `reason` is what the system prompt says.
@MainActor
public protocol VaultKey: AnyObject {
    /// A new random data key and its wrapped form, for a vault that does not exist yet. Needs no Touch ID.
    func newDataKey() throws(VaultError) -> (key: [UInt8], wrapped: [UInt8])
    func unwrap(_ wrapped: [UInt8], reason: String) async throws(VaultError) -> [UInt8]
}

/// Port (F11): the sealed vault on disk. Encryption with the data key happens behind it.
@MainActor
public protocol VaultStore: AnyObject {
    /// `nil` while no vault was ever written.
    func wrappedKey() throws(VaultError) -> [UInt8]?
    func read(with key: [UInt8]) throws(VaultError) -> Vault
    func write(_ vault: Vault, wrappedKey: [UInt8], with key: [UInt8]) throws(VaultError)
}

/// Port (F11): who used which secrets, never their values.
@MainActor
public protocol VaultAudit: AnyObject {
    func append(_ entry: VaultAuditEntry) throws(VaultError)
    func entries(for project: ProjectKey) -> [VaultAuditEntry]
}

/// Port (F11): the project's `.env` files. Writes are atomic and keep the file's permissions.
@MainActor
public protocol EnvFiles: AnyObject {
    func read(_ path: String) throws(VaultError) -> [UInt8]
    func write(_ bytes: [UInt8], to path: String) throws(VaultError)
    /// The names of the files directly in `folder`; an unreadable folder has none.
    func names(in folder: String) -> [String]
    /// Whether git ever committed this path (its values would still be in `.git`).
    func isInGitHistory(_ path: String) async -> Bool
}

/// Port (F11): the recovery copy's encryption with a passphrase the user chooses.
public protocol RecoveryCipher: Sendable {
    func seal(_ vault: Vault, passphrase: String) throws(VaultError) -> [UInt8]
    func open(_ bytes: [UInt8], passphrase: String) throws(VaultError) -> Vault
}
