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

    public func write(_ bytes: [UInt8], to path: String) throws(VaultError) {
        let file = URL(filePath: path)
        let manager = FileManager.default
        let mode = (try? manager.attributesOfItem(atPath: path)[.posixPermissions] as? Int) ?? 0o600
        let temporary = file.deletingLastPathComponent().appending(path: ".\(file.lastPathComponent).\(UUID()).tmp")
        do {
            guard
                manager.createFile(atPath: temporary.path, contents: Data(bytes), attributes: [.posixPermissions: mode])
            else { throw CocoaError(.fileWriteUnknown) }
            guard rename(temporary.path, path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } catch {
            try? manager.removeItem(at: temporary)
            throw .unreadable(operation: "write \(path)", cause: String(describing: error))
        }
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
