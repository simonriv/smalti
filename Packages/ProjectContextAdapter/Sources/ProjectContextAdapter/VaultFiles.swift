import Foundation
import SmaltiCore

/// The project's `.env` files for the migration (spec F11): atomic writes that keep the file's permissions, and
/// whether git ever committed the file (`git log --all`), read-only.
@MainActor
public final class FileEnvFiles: EnvFiles {
    private static let git = "/usr/bin/git"
    private let runner: any CommandRunner

    public init(runner: any CommandRunner = SystemCommandRunner()) {
        self.runner = runner
    }

    public func read(_ path: String) throws(VaultError) -> [UInt8] {
        do { return Array(try Data(contentsOf: URL(filePath: path))) } catch {
            throw .unreadable(operation: "read \(path)", cause: String(describing: error))
        }
    }

    /// Writes the file a link points to, never the link (review 1, I5), keeping its permissions; the bytes reach
    /// the disk before the rename (`F_FULLFSYNC`, review 1, M9).
    public func write(_ bytes: [UInt8], to path: String) throws(VaultError) {
        let real = FileTreeFiles().realPath(path)
        let manager = FileManager.default
        let mode = (try? manager.attributesOfItem(atPath: real)[.posixPermissions] as? Int) ?? 0o600
        let file = URL(filePath: real)
        let temporary = file.deletingLastPathComponent().appending(path: ".\(file.lastPathComponent).\(UUID()).tmp")
        do {
            try DurableFile.write(bytes, to: temporary.path, mode: mode_t(mode))
            guard rename(temporary.path, real) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } catch {
            try? manager.removeItem(at: temporary)
            throw .unreadable(operation: "write \(path)", cause: String(describing: error))
        }
    }

    public func names(in folder: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
    }

    public func isInGitHistory(_ path: String) async -> Bool {
        let file = URL(filePath: path)
        let output = try? await runner.run(
            Self.git, ["log", "--all", "--format=%H", "-1", "--", file.lastPathComponent],
            in: file.deletingLastPathComponent().path, timeout: .seconds(5))
        return !(output ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// The real file tree for `ProjectIdentity` (spec F11).
public struct FileTreeFiles: TreeFiles {
    public init() {}

    public func kind(at path: String) -> TreeEntryKind? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return nil }
        return isDirectory.boolValue ? .directory : .file
    }

    public func text(at path: String) -> String? { try? String(contentsOfFile: path, encoding: .utf8) }

    public func realPath(_ path: String) -> String {
        guard let resolved = Darwin.realpath(path, nil) else { return (path as NSString).standardizingPath }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

/// A new file whose bytes are on the disk when `write` returns.
enum DurableFile {
    static func write(_ bytes: [UInt8], to path: String, mode: mode_t) throws {
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        _ = fchmod(fd, mode)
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
}
