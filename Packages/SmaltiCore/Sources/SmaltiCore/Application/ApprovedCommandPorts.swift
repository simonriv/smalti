public enum ApprovedCommandsError: Error, Equatable, Sendable {
    case unreadable(path: String, reason: String)
    case unwritable(path: String, reason: String)
    /// Written by another version of Smalti: left as it is.
    case unsupportedVersion(path: String)
}

/// Port (A1): the commands approved for good, per project, kept outside every repository.
@MainActor
public protocol ApprovedCommands: AnyObject {
    func all() throws(ApprovedCommandsError) -> [ApprovedCommand]
    func replace(with commands: [ApprovedCommand]) throws(ApprovedCommandsError)
}

/// Port (A1): a one-way digest of a command's exact text, so the text never reaches the disk.
public protocol CommandDigest: Sendable {
    func digest(_ command: String) -> String
}
