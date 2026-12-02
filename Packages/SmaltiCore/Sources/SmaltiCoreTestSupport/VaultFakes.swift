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

    public func newDataKey() throws(VaultError) -> (key: [UInt8], wrapped: [UInt8]) {
        let key = (0..<32).map { UInt8($0) }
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
