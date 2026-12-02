import Foundation

/// F10 (final review): when ⇧⌘↩ / ⇧⌘⎋ may decide a review. A key right after one decided an approval, in the focused
/// pane or in the review's agent pane (the focus may already be on Neovim), was meant for that approval: the card
/// has just changed to a review the user has not read.
@MainActor
public struct ReviewKeys {
    private let approvals: AgentApprovals

    public init(approvals: AgentApprovals) {
        self.approvals = approvals
    }

    public func mayDecide(_ review: PendingReview, focused: PaneID, now: Date) -> Bool {
        !approvals.decidedRecently(in: focused, now: now) && !approvals.decidedRecently(in: review.pane, now: now)
    }
}
