import CryptoKit
import Foundation
import SmaltiCore

/// `CommandDigest` (spec F7.5 A1, review 1): HMAC-SHA256 of the command's UTF-8 bytes with a random 256-bit key made
/// once per install, `approved-commands.key` (owner-only) in the state directory. Without the key, a weak password in
/// a remembered command cannot be guessed from `approved-commands.json`. Not the Keychain: an ad hoc signed app would
/// be asked for access again after every update.
public final class KeyedCommandDigest: CommandDigest, @unchecked Sendable {
    // Unchecked: `key` is written once, under `lock`.
    static let fileName = "approved-commands.key"
    private static let keyBytes = 32

    private let directory: URL
    private let lock = NSLock()
    private var key: SymmetricKey?

    public init(directory: URL) {
        self.directory = directory
    }

    private var file: URL { directory.appending(path: Self.fileName) }
    private var path: String { file.path(percentEncoded: false) }

    public func digest(_ command: String) throws(ApprovedCommandsError) -> String {
        let key = try installKey()
        return HMAC<SHA256>.authenticationCode(for: Data(command.utf8), using: key)
            .map { String(format: "%02x", $0) }.joined()
    }

    private func installKey() throws(ApprovedCommandsError) -> SymmetricKey {
        lock.lock()
        defer { lock.unlock() }
        if let key { return key }
        let loaded: SymmetricKey
        if let stored = try storedKey() {
            loaded = stored
        } else {
            loaded = try newKey()
        }
        key = loaded
        return loaded
    }

    private func storedKey() throws(ApprovedCommandsError) -> SymmetricKey? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        // Final review: a key there but unreadable is an error; a new one would silently void every approval.
        guard let data = FileManager.default.contents(atPath: path) else {
            throw .unreadable(path: path, reason: "cannot be read")
        }
        guard data.count == Self.keyBytes else { throw .unreadable(path: path, reason: "key of \(data.count) bytes") }
        return SymmetricKey(data: data)
    }

    private func newKey() throws(ApprovedCommandsError) -> SymmetricKey {
        let key = SymmetricKey(size: .bits256)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // Safe: the buffer is copied into `Data` inside the closure and never escapes it.
            try AtomicFile.write(key.withUnsafeBytes { Data($0) }, to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        } catch let failure as SessionArchiveFailure {
            throw .unwritable(path: path, reason: failure.reason)
        } catch {
            throw .unwritable(path: path, reason: error.localizedDescription)
        }
        return key
    }
}
