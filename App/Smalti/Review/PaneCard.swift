import SmaltiCore

/// What the card at the bottom of a pane shows: a command waiting for approval (F7.5) or, without one, the review
/// its agent waits on (F10).
enum PaneCard: Equatable {
    case approval(ApprovalCardContent)
    case review(ReviewCardContent)
}
