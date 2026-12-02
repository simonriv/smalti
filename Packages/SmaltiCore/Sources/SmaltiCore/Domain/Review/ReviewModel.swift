import Foundation

/// A file the change touches (spec F10), as git names it.
public struct ChangedFile: Equatable, Sendable, Codable {
    public enum Status: String, Sendable, Codable {
        case added = "A"
        case modified = "M"
        case deleted = "D"
        case renamed = "R"
    }

    public let path: String
    /// Where a renamed file came from.
    public let oldPath: String?
    public let status: Status
    public let isBinary: Bool

    public init(path: String, oldPath: String? = nil, status: Status, isBinary: Bool = false) {
        self.path = path
        self.oldPath = oldPath
        self.status = status
        self.isBinary = isBinary
    }
}

/// What is about to be integrated: the commits from the merge base with `baseBranch` up to `HEAD`.
public struct ReviewChangeSet: Equatable, Sendable {
    public let root: String
    /// The checked-out branch, or `HEAD` when detached.
    public let headBranch: String
    public let baseBranch: String
    /// The merge base the diff starts from.
    public let baseRevision: String
    public let headRevision: String
    public let files: [ChangedFile]
    /// Files with changes that are not committed: they do not travel with the integration.
    public let uncommittedCount: Int

    public init(
        root: String, headBranch: String, baseBranch: String, baseRevision: String, headRevision: String,
        files: [ChangedFile], uncommittedCount: Int
    ) {
        self.root = root
        self.headBranch = headBranch
        self.baseBranch = baseBranch
        self.baseRevision = baseRevision
        self.headRevision = headRevision
        self.files = files
        self.uncommittedCount = uncommittedCount
    }

    public var isEmpty: Bool { files.isEmpty }
}

/// A comment on a line or a range of one side of a file's diff.
public struct ReviewComment: Equatable, Sendable, Codable {
    public enum Side: String, Sendable, Codable {
        case base
        case head
    }

    public let path: String
    public let side: Side
    public let lines: ClosedRange<Int>
    /// The commented lines as Neovim showed them.
    public let quote: [String]
    public let text: String

    public init(path: String, side: Side, lines: ClosedRange<Int>, quote: [String], text: String) {
        self.path = path
        self.side = side
        self.lines = lines
        self.quote = quote
        self.text = text
    }

    private enum CodingKeys: String, CodingKey {
        case path, side, start, end, quote, text
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let start = try container.decode(Int.self, forKey: .start)
        let end = try container.decode(Int.self, forKey: .end)
        guard start >= 1, end >= start else {
            throw DecodingError.dataCorruptedError(
                forKey: .end, in: container, debugDescription: "lines \(start)–\(end) are not a range")
        }
        path = try container.decode(String.self, forKey: .path)
        side = try container.decode(Side.self, forKey: .side)
        lines = start...end
        quote = try container.decode([String].self, forKey: .quote)
        text = try container.decode(String.self, forKey: .text)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(path, forKey: .path)
        try container.encode(side, forKey: .side)
        try container.encode(lines.lowerBound, forKey: .start)
        try container.encode(lines.upperBound, forKey: .end)
        try container.encode(quote, forKey: .quote)
        try container.encode(text, forKey: .text)
    }
}

/// The comments of one review as Neovim keeps them on disk while the user writes (spec F10).
public struct ReviewDraft: Equatable, Sendable, Codable {
    public static let currentVersion = 1

    public let version: Int
    public let id: UUID
    public let comments: [ReviewComment]

    public init(id: UUID, comments: [ReviewComment]) {
        self.version = Self.currentVersion
        self.id = id
        self.comments = comments
    }

    private enum CodingKeys: String, CodingKey {
        case version, id, comments
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        guard version == Self.currentVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .version, in: container, debugDescription: "draft version \(version) is not supported")
        }
        id = try container.decode(UUID.self, forKey: .id)
        comments = try container.decode([ReviewComment].self, forKey: .comments)
    }
}
