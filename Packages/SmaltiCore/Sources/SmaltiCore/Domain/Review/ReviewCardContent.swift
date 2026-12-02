import Foundation

/// What a pane's review card shows (spec F10, «Huecos de diseño»: F7.5's card with the review's words): the held
/// command, what it would integrate (or why git could not tell), uncommitted files, and the keys that decide it.
public struct ReviewCardContent: Equatable, Sendable {
    /// Where the card is shown: its workspace's name, the keymap, and whether a Neovim can show the review.
    public struct Context: Equatable, Sendable {
        public let workspace: String
        public let keys: Keymap
        public let hasEditor: Bool

        public init(workspace: String, keys: Keymap, hasEditor: Bool) {
            self.workspace = workspace
            self.keys = keys
            self.hasEditor = hasEditor
        }
    }

    public let review: PendingReview
    public let workspace: String
    public let approveKeys: String
    public let sendKeys: String
    public let hasEditor: Bool
    public let now: Date
    public let texts: ReviewTexts

    public init(review: PendingReview, context: Context, now: Date, texts: ReviewTexts) {
        self.review = review
        workspace = context.workspace
        hasEditor = context.hasEditor
        let keys = context.keys
        // Unbound keys point at ⌘K, which lists every waiting review.
        let palette = keys.chord(for: .paletteOpen)?.display ?? "⌘K"
        approveKeys = keys.chord(for: .guardApprove)?.display ?? palette
        sendKeys = keys.chord(for: .guardReject)?.display ?? palette
        self.now = now
        self.texts = texts
    }

    public var title: String { texts.cardTitle }

    public var command: String { review.command }

    /// «feature/x → develop · 2 archivos», or why there is nothing to show.
    public var summary: String {
        guard let set = review.changeSet else { return review.problem ?? "" }
        return texts.cardSummary([
            "branch": set.headBranch, "base": set.baseBranch, "files": texts.files(set.files.count),
        ])
    }

    /// Without a Neovim, how to decide; else the uncommitted files left out of the review; nil when neither.
    public var note: String? {
        if !hasEditor { return texts.noEditor(["approve": approveKeys, "send": sendKeys]) }
        guard let count = review.changeSet?.uncommittedCount, count > 0 else { return nil }
        return texts.uncommitted(count)
    }

    /// «vence en 10 min» (never below 1), or where the outcome goes once the deadline passed.
    public var ending: String {
        guard !review.isExpired else { return texts.expiredNote }
        let minutes = max(1, Int((review.deadline.timeIntervalSince(now) / 60).rounded(.up)))
        return texts.expires(["minutes": String(minutes)])
    }

    public var footer: String {
        texts.cardFooter(["approve": approveKeys, "send": sendKeys, "expires": ending])
    }
}
