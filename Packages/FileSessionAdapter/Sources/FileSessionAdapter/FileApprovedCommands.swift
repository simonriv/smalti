import Foundation
import SmaltiCore

/// `ApprovedCommands` as `approved-commands.json` in Smalti's state directory (spec F7.5 A1), next to
/// `projects.json`: owner-only and written atomically. It holds digests and redacted text, never a command. A file
/// that cannot be read, or that another version wrote, is an error and is never written over: approvals then ask.
@MainActor
public final class FileApprovedCommands: ApprovedCommands {
    static let fileName = "approved-commands.json"
    static let formatVersion = 1

    private struct Stored: Codable {
        let version: Int
        let commands: [ApprovedCommand]
    }

    private struct Version: Codable {
        let version: Int
    }

    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    private var file: URL { directory.appending(path: Self.fileName) }
    private var path: String { file.path(percentEncoded: false) }

    public func all() throws(ApprovedCommandsError) -> [ApprovedCommand] {
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        // Final review: there but unreadable (permissions, a folder) is not empty: it would be written over.
        guard let data = FileManager.default.contents(atPath: path) else {
            throw .unreadable(path: path, reason: "cannot be read")
        }
        return try decode(data)
    }

    public func replace(with commands: [ApprovedCommand]) throws(ApprovedCommandsError) {
        _ = try all()
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let data = try Self.encoder.encode(Stored(version: Self.formatVersion, commands: commands))
            try AtomicFile.write(data, to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        } catch let failure as SessionArchiveFailure {
            throw .unwritable(path: path, reason: failure.reason)
        } catch {
            throw .unwritable(path: path, reason: error.localizedDescription)
        }
    }

    private func decode(_ data: Data) throws(ApprovedCommandsError) -> [ApprovedCommand] {
        let version: Int
        do {
            version = try JSONDecoder().decode(Version.self, from: data).version
        } catch {
            throw .unreadable(path: path, reason: error.localizedDescription)
        }
        guard version == Self.formatVersion else { throw .unsupportedVersion(path: path) }
        do {
            return try JSONDecoder().decode(Stored.self, from: data).commands
        } catch {
            throw .unreadable(path: path, reason: error.localizedDescription)
        }
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()
}
