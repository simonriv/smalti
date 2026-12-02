import Foundation
import SmaltiCore

/// `ReviewDrafts` in `<state>/reviews` (spec F10): `<id>.json` is written by Neovim's review script as the user
/// comments; `<id>-overflow.md` holds the comments that did not fit the prompt. Owner-only.
@MainActor
public final class FileReviewDrafts: ReviewDrafts {
    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    private var root: String {
        let path = directory.path(percentEncoded: false)
        return path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    public func draftPath(for id: UUID) -> String { root + "/" + id.uuidString + ".json" }

    public func overflowPath(for id: UUID) -> String { root + "/" + id.uuidString + "-overflow.md" }

    public func read(_ id: UUID) throws(ReviewDraftsError) -> ReviewDraft? {
        let path = draftPath(for: id)
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        guard let data = FileManager.default.contents(atPath: path) else {
            throw .unreadable(path: path, reason: "cannot be read")
        }
        do {
            return try JSONDecoder().decode(ReviewDraft.self, from: data)
        } catch {
            throw .unreadable(path: path, reason: String(describing: error))
        }
    }

    public func writeOverflow(_ text: String, for id: UUID) throws(ReviewDraftsError) {
        let path = overflowPath(for: id)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try AtomicFile.write(Data(text.utf8), to: URL(filePath: path))
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        } catch let failure as SessionArchiveFailure {
            throw .unwritable(path: path, reason: failure.reason)
        } catch {
            throw .unwritable(path: path, reason: error.localizedDescription)
        }
    }

    public func remove(_ id: UUID) {
        // A draft that is already gone is the outcome asked for.
        try? FileManager.default.removeItem(atPath: draftPath(for: id))
    }
}
