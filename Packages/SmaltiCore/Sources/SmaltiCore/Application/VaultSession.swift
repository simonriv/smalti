import Foundation

/// When the vault asks for Touch ID and how long it stays open (spec F11). Open means the data key is in memory:
/// for `[vault] unlock_minutes` after Touch ID, until the screen locks, the Mac sleeps or ⌘K closes it. With 0
/// minutes the key is never kept. Requests that arrive while Touch ID is showing wait for that same answer.
/// It schedules nothing: the app asks `expiresAt` and closes it then.
@MainActor
public final class VaultSession {
    private let key: any VaultKey
    private let store: any VaultStore
    private let now: @MainActor () -> Date
    private let didRead: @MainActor (Vault) -> Void
    private var settings: VaultSettings
    private var dataKey: [UInt8]?
    private var openedAt: Date?
    private var pending: Task<[UInt8], any Error>?
    private var isScreenLocked = false

    public init(
        key: any VaultKey, store: any VaultStore, settings: VaultSettings, now: @escaping @MainActor () -> Date,
        didRead: @escaping @MainActor (Vault) -> Void = { _ in }
    ) {
        self.key = key
        self.store = store
        self.settings = settings
        self.now = now
        self.didRead = didRead
    }

    public var isOpen: Bool {
        guard dataKey != nil, let expiresAt else { return false }
        return now() < expiresAt
    }

    public var expiresAt: Date? {
        openedAt.map { $0.addingTimeInterval(TimeInterval(settings.unlockMinutes * 60)) }
    }

    /// The vault's content; an empty vault (never written) needs no Touch ID.
    public func read(reason: String) async throws(VaultError) -> Vault {
        guard let wrapped = try store.wrappedKey() else { return .empty }
        let vault = try store.read(with: try await openKey(wrapped, reason: reason))
        didRead(vault)
        return vault
    }

    /// Reads, changes and writes the vault with one Touch ID; a failed write leaves the stored vault as it was.
    @discardableResult
    public func update<T>(reason: String, _ change: (inout Vault) throws(VaultError) -> T) async throws(VaultError)
        -> T
    {
        let wrapped: [UInt8]
        let key: [UInt8]
        var vault: Vault
        if let stored = try store.wrappedKey() {
            wrapped = stored
            key = try await openKey(stored, reason: reason)
            vault = try store.read(with: key)
        } else {
            guard !isScreenLocked else { throw .screenLocked }
            (key, wrapped) = try self.key.newDataKey()
            vault = .empty
        }
        let result = try change(&vault)
        try store.write(vault, wrappedKey: wrapped, with: key)
        guard try store.read(with: key) == vault else {
            throw .unreadable(operation: "verify vault", cause: "what was read back differs from what was written")
        }
        // Only now is a new key stored: a failed first change or write keeps nothing (review 1, I2).
        if !isOpen { keep(key) }
        didRead(vault)
        return result
    }

    /// Reads with a Touch ID of its own even while the vault is open (revealing a value), without opening it.
    public func readAuthorized(reason: String) async throws(VaultError) -> Vault {
        guard !isScreenLocked else { throw .screenLocked }
        guard let wrapped = try store.wrappedKey() else { return .empty }
        return try store.read(with: try await key.unwrap(wrapped, reason: reason))
    }

    public func close() {
        dataKey = nil
        openedAt = nil
    }

    public func screenLocked(_ isLocked: Bool) {
        isScreenLocked = isLocked
        if isLocked { close() }
    }

    public func update(_ settings: VaultSettings) {
        self.settings = settings
        if !isOpen { close() }
    }

    private func openKey(_ wrapped: [UInt8], reason: String) async throws(VaultError) -> [UInt8] {
        guard !isScreenLocked else { throw .screenLocked }
        if isOpen, let dataKey { return dataKey }
        close()
        let task: Task<[UInt8], any Error>
        if let pending {
            task = pending
        } else {
            let key = self.key
            task = Task { try await key.unwrap(wrapped, reason: reason) }
            pending = task
        }
        let unwrapped: [UInt8]
        do {
            unwrapped = try await task.value
        } catch let error as VaultError {
            pending = nil
            throw error
        } catch {
            pending = nil
            throw .unreadable(operation: "unwrap vault key", cause: String(describing: error))
        }
        pending = nil
        guard !isScreenLocked else { throw .screenLocked }
        keep(unwrapped)
        return unwrapped
    }

    private func keep(_ key: [UInt8]) {
        guard settings.unlockMinutes > 0, dataKey == nil else { return }
        dataKey = key
        openedAt = now()
    }
}
