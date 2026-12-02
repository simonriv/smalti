import Foundation

public enum ReviewChangesError: Error, Equatable, Sendable {
    case notARepository(path: String)
    case noBaseBranch(tried: [String])
    case gitFailed(operation: String, reason: String)
}

/// Port (F10): what the current branch would integrate, from its merge base with the first base branch that exists.
public protocol ReviewChanges: Sendable {
    func changes(in directory: String, baseBranches: [String]) async throws(ReviewChangesError) -> ReviewChangeSet
}

public enum ReviewDraftsError: Error, Equatable, Sendable {
    case unreadable(path: String, reason: String)
    case unwritable(path: String, reason: String)

    public var detail: String {
        switch self {
        case .unreadable(let path, let reason), .unwritable(let path, let reason): "\(path): \(reason)"
        }
    }
}

/// Port (F10): the comments Neovim keeps on disk while the user reviews, and the file that holds what does not
/// fit the prompt.
@MainActor
public protocol ReviewDrafts: AnyObject {
    func draftPath(for id: UUID) -> String
    func overflowPath(for id: UUID) -> String
    /// nil when Neovim has not written any comment yet.
    func read(_ id: UUID) throws(ReviewDraftsError) -> ReviewDraft?
    func writeOverflow(_ text: String, for id: UUID) throws(ReviewDraftsError)
    /// Removes the draft only: the overflow file stays, the prompt Claude read points at it.
    func remove(_ id: UUID)
}

/// What Neovim's review script asks through `smalti review <action> --id <id>`.
public enum ReviewAction: String, Sendable, CaseIterable {
    case submit
    case approve
    case close
}

public struct ReviewActionRequest: Equatable, Sendable {
    public let id: UUID
    public let action: ReviewAction
    /// The pane the request came from (`SMALTI_PANE_ID`); only the review's own Neovim pane may decide.
    public let pane: PaneID?

    public init(id: UUID, action: ReviewAction, pane: PaneID?) {
        self.id = id
        self.action = action
        self.pane = pane
    }
}

/// Port (F10): the decisions Neovim sends while a review is open.
@MainActor
public protocol ReviewActions: AnyObject {
    /// One consumer: iterate it once.
    func reviewActions() -> AsyncStream<ReviewActionRequest>
}
