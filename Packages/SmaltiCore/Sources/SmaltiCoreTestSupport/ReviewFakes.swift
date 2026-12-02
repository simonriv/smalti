import Foundation
import SmaltiCore
import Synchronization

/// `ReviewChanges` answering from a table by directory; a directory with no entry is not a repository.
public final class FakeReviewChanges: ReviewChanges {
    private let results: Mutex<[String: Result<ReviewChangeSet, ReviewChangesError>]>
    private let asked = Mutex<[String]>([])

    public init(_ results: [String: Result<ReviewChangeSet, ReviewChangesError>] = [:]) {
        self.results = Mutex(results)
    }

    public var directories: [String] { asked.withLock { $0 } }

    public func set(_ result: Result<ReviewChangeSet, ReviewChangesError>, for directory: String) {
        results.withLock { $0[directory] = result }
    }

    public func changes(in directory: String, baseBranches: [String]) async throws(ReviewChangesError)
        -> ReviewChangeSet
    {
        asked.withLock { $0.append(directory) }
        let result = results.withLock { $0[directory] } ?? .failure(.notARepository(path: directory))
        return try result.get()
    }
}

/// `ReviewDrafts` in memory; `readFailure` and `writeFailure` make those calls fail.
@MainActor
public final class InMemoryReviewDrafts: ReviewDrafts {
    public var drafts: [UUID: ReviewDraft] = [:]
    public private(set) var overflows: [UUID: String] = [:]
    public private(set) var removed: [UUID] = []
    public var readFailure: ReviewDraftsError?
    public var writeFailure: ReviewDraftsError?

    public init() {}

    public func draftPath(for id: UUID) -> String { "/state/reviews/\(id.uuidString).json" }
    public func overflowPath(for id: UUID) -> String { "/state/reviews/\(id.uuidString)-overflow.md" }

    public func read(_ id: UUID) throws(ReviewDraftsError) -> ReviewDraft? {
        if let readFailure { throw readFailure }
        return drafts[id]
    }

    public func writeOverflow(_ text: String, for id: UUID) throws(ReviewDraftsError) {
        if let writeFailure { throw writeFailure }
        overflows[id] = text
    }

    public func remove(_ id: UUID) {
        drafts[id] = nil
        removed.append(id)
    }
}

/// `PaneTyping` that records what was typed where.
@MainActor
public final class FakePaneTyping: PaneTyping {
    public private(set) var typed: [(text: String, submit: Bool, pane: PaneID)] = []

    public init() {}

    public func type(_ text: String, submit: Bool, in pane: PaneID) {
        typed.append((text, submit, pane))
    }
}
