import Foundation

/// What a pane's approval card shows (spec F7.5): its oldest waiting command, how many wait, and the keys.
public struct ApprovalCardContent: Equatable, Sendable {
    public let approval: PendingApproval
    public let count: Int
    public let workspace: String
    public let approveKeys: String
    public let rejectKeys: String
    /// A1.
    public let alwaysKeys: String
    public let now: Date
    public let texts: GuardTexts

    public init(approval: PendingApproval, count: Int, workspace: String, keys: Keymap, now: Date, texts: GuardTexts) {
        self.approval = approval
        self.count = count
        self.workspace = workspace
        // Review 2: unbound keys point at ⌘K, which lists every waiting command.
        let palette = keys.chord(for: .paletteOpen)?.display ?? "⌘K"
        approveKeys = keys.chord(for: .guardApprove)?.display ?? palette
        rejectKeys = keys.chord(for: .guardReject)?.display ?? palette
        alwaysKeys = keys.chord(for: .guardApproveAlways)?.display ?? palette
        self.now = now
        self.texts = texts
    }

    /// The same waiting command: the card keeps its scroll and selection and only refreshes the counter and footer
    /// (review 2: `now` changes on every refresh).
    public func showsSameCommand(as other: ApprovalCardContent) -> Bool { approval.id == other.approval.id }

    public var counter: String { texts.counter(["count": String(count)]) }

    /// «vence en 10 min», or (A1) «pasa a Claude en 2 min» when it will be handed over; never below 1.
    public var expiresText: String {
        let moment = approval.delegateAt ?? approval.deadline
        let minutes = max(1, Int((moment.timeIntervalSince(now) / 60).rounded(.up)))
        let template = approval.delegateAt == nil ? texts.expires : texts.handsOver
        return template(["minutes": String(minutes)])
    }

    /// A1: «aprobar siempre en este proyecto», saying so when it is against production; nil for a command the CLI
    /// cut, which cannot be remembered.
    public var alwaysText: String? {
        guard approval.canBeRemembered else { return nil }
        return approval.subject.environment.kind == .production ? texts.alwaysAgainstProduction : texts.always
    }

    public var footer: String {
        let always = alwaysText.map { texts.alwaysPart(["keys": alwaysKeys, "text": $0]) } ?? ""
        return texts.footer(["approve": approveKeys, "always": always, "reject": rejectKeys, "expires": expiresText])
    }
}
