/// Shows a review change on the agent's pane (spec F10): amber with «espera tu revisión» and a notification while
/// it waits, working again once the review is decided or its hook was answered.
@MainActor
public struct HandleReviewChange {
    private let notifier: any Notifier
    private let texts: StatusTexts

    public init(notifier: any Notifier, texts: StatusTexts) {
        self.notifier = notifier
        self.texts = texts
    }

    public func execute(_ change: ReviewChange, in set: inout WorkspaceSet) {
        switch change {
        case .waiting(let review):
            wait(review, in: &set)
            notify(review, in: set)
        case .rescheduled(let review), .reopen(let review):
            guard !review.isExpired else { return }
            wait(review, in: &set)
        case .expired(let review): settle(review.pane, in: &set)
        case .decided(_, let pane): settle(pane, in: &set)
        case .closed, .deliver, .problem: break
        }
    }

    private func wait(_ review: PendingReview, in set: inout WorkspaceSet) {
        update(review.pane, in: &set) {
            $0.waitingForReview(command: review.command, in: review.pane, at: review.since)
        }
    }

    private func settle(_ pane: PaneID, in set: inout WorkspaceSet) {
        update(pane, in: &set) { $0.reviewSettled(in: pane) }
    }

    private func notify(_ review: PendingReview, in set: WorkspaceSet) {
        guard let owner = set.workspace(containing: review.pane),
            let workspace = set.workspaces.first(where: { $0.id == owner }),
            let pane = workspace.panes.first(where: { $0.id == review.pane })
        else { return }
        let reason = AttentionReason.review(command: review.command)
        notifier.notify(.make(reason, at: (workspace.name, pane.workingDirectory, pane.id), texts: texts))
    }

    private func update(_ pane: PaneID, in set: inout WorkspaceSet, _ transform: (Workspace) -> Workspace) {
        guard let owner = set.workspace(containing: pane) else { return }
        set = set.updating(owner, transform)
    }
}
