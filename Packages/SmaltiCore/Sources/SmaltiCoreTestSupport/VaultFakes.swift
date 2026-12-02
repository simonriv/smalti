import Foundation
import SmaltiCore

/// A file tree in memory for `ProjectIdentity`: folders, files with text and symlinks (`realPath` follows them and
/// normalizes `.` and `..`).
public struct InMemoryTreeFiles: TreeFiles {
    public var directories: Set<String>
    public var files: [String: String]
    public var links: [String: String]

    public init(directories: Set<String> = [], files: [String: String] = [:], links: [String: String] = [:]) {
        self.directories = directories
        self.files = files
        self.links = links
    }

    public func kind(at path: String) -> TreeEntryKind? {
        let real = realPath(path)
        if directories.contains(real) { return .directory }
        return files[real] == nil ? nil : .file
    }

    public func text(at path: String) -> String? { files[realPath(path)] }

    public func realPath(_ path: String) -> String {
        var parts: [String] = []
        for part in path.split(separator: "/") {
            switch part {
            case ".": continue
            case "..": _ = parts.popLast()
            default: parts.append(String(part))
            }
            let joined = "/" + parts.joined(separator: "/")
            if let target = links[joined] { parts = target.split(separator: "/").map(String.init) }
        }
        return "/" + parts.joined(separator: "/")
    }
}

/// `VaultKey` in memory: the data key is "wrapped" by reversing it. `unwrap` can be told to cancel, and to wait for
/// `release()` so a test can stack concurrent requests on one Touch ID.
@MainActor
public final class FakeVaultKey: VaultKey {
    public var unwrapCount = 0
    public var reasons: [String] = []
    public var shouldCancel = false
    public var isHeld = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init() {}

    private var created = 0

    /// A different key each time, like the real ones (review 1, I2).
    public func newDataKey() throws(VaultError) -> (key: [UInt8], wrapped: [UInt8]) {
        created += 1
        let key = (0..<32).map { UInt8(truncatingIfNeeded: $0 + created) }
        return (key, key.reversed())
    }

    public func unwrap(_ wrapped: [UInt8], reason: String) async throws(VaultError) -> [UInt8] {
        unwrapCount += 1
        reasons.append(reason)
        if isHeld { await withCheckedContinuation { waiting.append($0) } }
        if shouldCancel { throw .cancelled }
        return wrapped.reversed()
    }

    /// Lets every held `unwrap` finish.
    public func release() {
        isHeld = false
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

/// `VaultStore` in memory; it refuses a read with a key that is not the one it was written with.
@MainActor
public final class InMemoryVaultStore: VaultStore {
    public private(set) var vault: Vault?
    public private(set) var wrapped: [UInt8]?
    private var key: [UInt8]?
    public var writeCount = 0
    public var failNextWrite = false
    /// Runs as the vault is written: something else happening while Touch ID was up.
    public var whileWriting: () -> Void = {}

    public init() {}

    public func wrappedKey() throws(VaultError) -> [UInt8]? { wrapped }

    public func read(with key: [UInt8]) throws(VaultError) -> Vault {
        guard key == self.key else { throw .tampered }
        return vault ?? .empty
    }

    public func write(_ vault: Vault, wrappedKey: [UInt8], with key: [UInt8]) throws(VaultError) {
        if failNextWrite {
            failNextWrite = false
            throw .unreadable(operation: "write vault", cause: "injected")
        }
        whileWriting()
        self.vault = vault
        self.wrapped = wrappedKey
        self.key = key
        writeCount += 1
    }
}

/// `VaultAudit` in memory.
@MainActor
public final class InMemoryVaultAudit: VaultAudit {
    public private(set) var all: [VaultAuditEntry] = []

    public init() {}

    public func append(_ entry: VaultAuditEntry) throws(VaultError) { all.append(entry) }

    public func entries(for project: ProjectKey) -> [VaultAuditEntry] { all.filter { $0.project == project } }
}

/// `EnvFiles` in memory: files by path, a set of paths git has seen, and a failure to inject on the next write.
@MainActor
public final class InMemoryEnvFiles: EnvFiles {
    public var files: [String: [UInt8]] = [:]
    public var inGitHistory: Set<String> = []
    public var failNextWrite = false
    public var writeCount = 0

    public init() {}

    public func read(_ path: String) throws(VaultError) -> [UInt8] {
        guard let bytes = files[path] else { throw .unreadable(operation: "read \(path)", cause: "no such file") }
        return bytes
    }

    public func write(_ bytes: [UInt8], to path: String) throws(VaultError) {
        if failNextWrite {
            failNextWrite = false
            throw .unreadable(operation: "write \(path)", cause: "injected")
        }
        files[path] = bytes
        writeCount += 1
    }

    public func isInGitHistory(_ path: String) async -> Bool { inGitHistory.contains(path) }

    public func names(in folder: String) -> [String] {
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        return files.keys.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
            .filter { !$0.contains("/") }
    }
}

/// `RecoveryCipher` that "seals" with the passphrase as a prefix: enough to test the merge and the wrong passphrase.
public struct FakeRecoveryCipher: RecoveryCipher {
    public init() {}

    public func seal(_ vault: Vault, passphrase: String) throws(VaultError) -> [UInt8] {
        let body: [UInt8]
        do { body = Array(try JSONEncoder().encode(vault)) } catch {
            throw .unreadable(operation: "encode", cause: "\(error)")
        }
        return Array(passphrase.utf8) + [0] + body
    }

    public func open(_ bytes: [UInt8], passphrase: String) throws(VaultError) -> Vault {
        let prefix = Array(passphrase.utf8) + [0]
        guard bytes.starts(with: prefix) else { throw .wrongPassphrase }
        do { return try JSONDecoder().decode(Vault.self, from: Data(bytes.dropFirst(prefix.count))) } catch {
            throw .tampered
        }
    }
}
