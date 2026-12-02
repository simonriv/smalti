import Foundation

/// A command waiting for the user in a pane.
public struct PendingApproval: Equatable, Sendable {
    public let id: UUID
    public let pane: PaneID
    public let subject: ApprovalSubject
    public let since: Date
    public let deadline: Date
    /// A1: when it goes to Claude's own prompt; nil when delegation is off or would come after `deadline`.
    public let delegateAt: Date?
    /// A1: the root of the pane's project (its git root, else its directory).
    public let project: String
    /// A1 (review 2): false for a command the CLI cut, which «aprobar siempre» cannot remember.
    public let canBeRemembered: Bool

    public init(
        id: UUID, pane: PaneID, subject: ApprovalSubject, since: Date, deadline: Date, delegateAt: Date? = nil,
        project: String = "", canBeRemembered: Bool = true
    ) {
        self.canBeRemembered = canBeRemembered
        self.id = id
        self.pane = pane
        self.subject = subject
        self.since = since
        self.deadline = deadline
        self.delegateAt = delegateAt
        self.project = project
    }

    /// The next moment something happens to it on its own.
    var nextEvent: Date { delegateAt.map { min($0, deadline) } ?? deadline }
}

/// What a key press on a pane's approval did.
public enum ApprovalOutcome: Equatable, Sendable {
    case decided
    case nothingWaiting
    /// The card showed this command a moment ago: the press was meant for the previous one.
    case tooSoon
}

public enum AgentApprovalChange: Equatable, Sendable {
    case waiting(PendingApproval)
    /// Decided, expired or dropped; `remaining` is how many still wait in the same pane.
    case settled(PendingApproval, approved: Bool, remaining: Int)
    /// A1: handed to Claude's own permission prompt.
    case delegated(PendingApproval, remaining: Int)
    /// A1: approved for good in `project`, so no card was shown.
    case allowedByRule(pane: PaneID, project: String)
    /// A1 (review 1): the remembered approvals could not be read or written; the pane's card asks instead.
    case rememberedUnavailable(pane: PaneID, ApprovedCommandsError)
    /// The CLI refused to let the pane's agent read a secret.
    case blocked(pane: PaneID, path: String)
}

/// The approvals Smalti holds (spec F7.5): it decides each guarded call again with the user's `[guards]`, queues the
/// ones that ask, and answers each exactly once: approved, rejected, expired, pane closed or app stopping.
@MainActor
public final class AgentApprovals {
    public nonisolated static let standardTimeout: TimeInterval = 600
    public nonisolated static let maximumPending = 32

    public var settings = GuardSettings.standard
    public var onChange: ((AgentApprovalChange) -> Void)?
    /// A1: the commands approved for good; nil remembers nothing.
    public var remembered: RememberedApprovals?
    /// F10: offered every call the guard allows; it may hold it for a review.
    public weak var followUp: (any AllowedToolUseFollowUp)?
    private let home: String
    private let timeout: TimeInterval
    private let projectRoot: (String) -> String
    private var isScreenLocked = false
    private var queue: [Entry] = []

    private struct Entry {
        let approval: PendingApproval
        /// F10: the original call, offered to `followUp` once approved.
        let request: GuardRequest
        let reply: @Sendable (GuardDecision) -> Void
        /// The exact text, only in memory, for «aprobar siempre»; nil when the CLI cut it.
        let command: String?
        /// The CLI can print an `ask` and the guard read the whole command (final review).
        let canBeHandedOver: Bool
    }
    private var lastKeyDecision: [PaneID: Date] = [:]

    private let texts: GuardTexts

    /// `projectRoot` turns a request's working directory into its project's root (A1).
    public init(
        home: String, timeout: TimeInterval = standardTimeout, texts: GuardTexts,
        projectRoot: @escaping (String) -> String = { $0 }
    ) {
        self.home = home
        self.timeout = timeout
        self.texts = texts
        self.projectRoot = projectRoot
    }

    public var allPending: [PendingApproval] { queue.map(\.approval) }

    public func pending(in pane: PaneID) -> [PendingApproval] {
        allPending.filter { $0.pane == pane }
    }

    /// The earliest delegation or deadline, for the app's timer; with delegation off, only deadlines.
    public var nextDeadline: Date? {
        allPending.map { isDelegating ? $0.nextEvent : $0.deadline }.min()
    }

    /// A1: one rule for every path, read from the current settings: anything above 0 hands requests over.
    private var isDelegating: Bool { settings.delegateAfterSeconds > 0 }

    /// When the timer hands a request over; nil when it would not come before the expiry (the lock still does).
    private var delegateAfter: TimeInterval? {
        let seconds = TimeInterval(settings.delegateAfterSeconds)
        return isDelegating && seconds < timeout ? seconds : nil
    }

    /// A1: with the screen locked nobody sees the card, so every request goes to Claude's own prompt at once (when
    /// delegation is on and its CLI can ask).
    public func screenLocked(_ isLocked: Bool) {
        isScreenLocked = isLocked
        guard isLocked, isDelegating else { return }
        for entry in queue where entry.canBeHandedOver { delegate(entry.approval) }
    }

    public func receive(_ request: GuardRequest) {
        if case .deny(let denial) = request.localVerdict { return blockedLocally(request, denial) }
        if request.isTruncated {
            return enqueue(request, ScreenToolUse.truncatedSubject(request.use.command, texts: texts))
        }
        let context = GuardContext(settings: settings, environmentHosts: request.environmentHosts, texts: texts)
        switch ScreenToolUse.verdict(for: request.use, context: context, home: home) {
        case .allow:
            allow(request)
        case .deny(let denial): request.reply(.deny(denial.reason))
        case .ask(let subject): askOrRemember(request, subject)
        }
    }

    private func askOrRemember(_ request: GuardRequest, _ subject: ApprovalSubject) {
        let project = projectRoot(request.use.cwd ?? home)
        guard !request.isTruncated, let command = request.use.command, let remembered else {
            return enqueue(request, subject)
        }
        do {
            guard try remembered.isRemembered(command, subject: subject, project: project) else {
                return enqueue(request, subject)
            }
        } catch {
            onChange?(.rememberedUnavailable(pane: request.pane, error))
            return enqueue(request, subject)
        }
        // Final review: held for a review instead, it was not allowed by the rule (yet).
        guard !allow(request) else { return }
        onChange?(.allowedByRule(pane: request.pane, project: project))
    }

    /// F10: an allowed call first goes to `followUp`, which may hold it for a review. True when it was held.
    @discardableResult
    private func allow(_ request: GuardRequest) -> Bool {
        if followUp?.takes(request) == true { return true }
        request.reply(.allow)
        return false
    }

    private func blockedLocally(_ request: GuardRequest, _ denial: GuardDenial) {
        request.reply(.deny(denial.reason))
        let context = GuardContext(settings: settings, environmentHosts: request.environmentHosts, texts: texts)
        guard case .deny(let local) = ScreenToolUse.verdict(for: request.use, context: context, home: home),
            case .secret(let path) = local.kind
        else { return }
        onChange?(.blocked(pane: request.pane, path: path))
    }

    private func enqueue(_ request: GuardRequest, _ subject: ApprovalSubject) {
        guard queue.count < Self.maximumPending else { return request.reply(.deny(texts.tooManyPending)) }
        let isHeld = followUp?.holds(request.use) ?? false
        let canBeHandedOver = request.acceptsQuestion && subject.isFullyJudged && !isHeld
        let approval = PendingApproval(
            id: request.id, pane: request.pane, subject: subject, since: request.receivedAt,
            deadline: request.receivedAt.addingTimeInterval(timeout),
            delegateAt: canBeHandedOver ? delegateAfter.map { request.receivedAt.addingTimeInterval($0) } : nil,
            project: projectRoot(request.use.cwd ?? home), canBeRemembered: !request.isTruncated)
        let isHandedOverAtOnce = isScreenLocked && isDelegating && canBeHandedOver
        queue.append(
            Entry(
                approval: approval, request: request, reply: request.reply,
                command: request.isTruncated ? nil : request.use.command,
                canBeHandedOver: canBeHandedOver))
        // Review 1 note: handed over at once, it never shows a card nor notifies about one.
        guard !isHandedOverAtOnce else { return delegate(approval) }
        onChange?(.waiting(approval))
    }

    private func delegate(_ approval: PendingApproval) {
        guard let index = queue.firstIndex(where: { $0.approval.id == approval.id }) else { return }
        let entry = queue.remove(at: index)
        entry.reply(.delegate(GuardReasons.delegated(approval.subject, project: approval.project, texts: texts)))
        onChange?(.delegated(approval, remaining: pending(in: approval.pane).count))
    }

    /// Final review: the hook was cancelled (Claude stopped waiting): its card goes away, nobody is answered.
    public func cancel(_ id: UUID) {
        settle(id, with: .deny(texts.cancelled), approved: false)
    }

    /// How long after a key decided one command the next key press is ignored: the card has just changed to another
    /// command the user has not read yet.
    public nonisolated static let rereadInterval: TimeInterval = 0.4

    /// ⇧⌘↩ on the pane: its oldest command, unless the card changed a moment ago.
    public func approveOldest(in pane: PaneID, now: Date) -> ApprovalOutcome {
        decideOldest(in: pane, now: now) { approveOldest(in: pane) }
    }

    public func rejectOldest(in pane: PaneID, now: Date) -> ApprovalOutcome {
        decideOldest(in: pane, now: now) { rejectOldest(in: pane) }
    }

    private func decideOldest(in pane: PaneID, now: Date, _ decide: () -> Bool) -> ApprovalOutcome {
        if let last = lastKeyDecision[pane], now.timeIntervalSince(last) < Self.rereadInterval,
            !pending(in: pane).isEmpty
        {
            return .tooSoon
        }
        guard decide() else { return .nothingWaiting }
        lastKeyDecision[pane] = now
        return .decided
    }

    /// F10 (review 2): a key decided a command of the pane a moment ago; the card may now show a review the user
    /// has not read.
    public func decidedRecently(in pane: PaneID, now: Date) -> Bool {
        lastKeyDecision[pane].map { now.timeIntervalSince($0) < Self.rereadInterval } ?? false
    }

    @discardableResult
    public func approveOldest(in pane: PaneID) -> Bool {
        guard let oldest = pending(in: pane).first else { return false }
        return approve(oldest.id)
    }

    @discardableResult
    public func rejectOldest(in pane: PaneID) -> Bool {
        guard let oldest = pending(in: pane).first else { return false }
        return reject(oldest.id)
    }

    /// False when it no longer waits (decided, expired or dropped meanwhile).
    @discardableResult
    public func approve(_ id: UUID) -> Bool {
        settle(id, with: .allow, approved: true)
    }

    /// A1, ⌥⇧⌘↩ on the pane: its oldest command, unless the card changed a moment ago.
    public func approveAlwaysOldest(in pane: PaneID, now: Date) throws(ApprovedCommandsError) -> ApproveAlwaysOutcome {
        if let last = lastKeyDecision[pane], now.timeIntervalSince(last) < Self.rereadInterval,
            !pending(in: pane).isEmpty
        {
            return .tooSoon
        }
        guard let oldest = pending(in: pane).first else { return .nothingWaiting }
        let outcome = try approveAlways(oldest.id)
        lastKeyDecision[pane] = now
        return outcome
    }

    /// A1: approves and remembers the command in its project. A command the CLI cut is approved but never
    /// remembered. If the store cannot be written nothing is decided and the card stays.
    @discardableResult
    public func approveAlways(_ id: UUID) throws(ApprovedCommandsError) -> ApproveAlwaysOutcome {
        guard let entry = queue.first(where: { $0.approval.id == id }) else { return .nothingWaiting }
        guard let command = entry.command, let remembered else {
            approve(id)
            return .approvedOnly
        }
        try remembered.remember(command, subject: entry.approval.subject, project: entry.approval.project)
        approve(id)
        return .remembered
    }

    @discardableResult
    public func reject(_ id: UUID) -> Bool {
        guard let subject = queue.first(where: { $0.approval.id == id })?.approval.subject else { return false }
        return settle(id, with: .deny(GuardReasons.rejected(subject, texts: texts)), approved: false)
    }

    @discardableResult
    public func expire(now: Date) -> Date? {
        let minutes = max(1, Int((timeout / 60).rounded(.up)))
        let before = pendingCounts()
        for entry in queue where entry.approval.deadline <= now {
            settle(
                entry.approval.id, with: .deny(GuardReasons.expired(minutes: minutes, texts: texts)), approved: false)
        }
        if isDelegating {
            for entry in queue where entry.approval.delegateAt.map({ $0 <= now }) == true { delegate(entry.approval) }
        }
        // Review 2 of A1 (I2): a card that changed on its own ignores a key pressed right after, as after a key.
        for (pane, count) in pendingCounts() where count < before[pane, default: 0] { lastKeyDecision[pane] = now }
        // Review 2: the caller reschedules from this, even when nothing expired (a clock set back).
        return nextDeadline
    }

    private func pendingCounts() -> [PaneID: Int] {
        Dictionary(grouping: allPending, by: \.pane).mapValues(\.count)
    }

    public func paneClosed(_ pane: PaneID) {
        for approval in pending(in: pane) { settle(approval.id, with: .deny(texts.paneClosed), approved: false) }
    }

    /// The panes every window still has: requests of any other pane are denied (closed pane or window).
    public func retain(_ panes: Set<PaneID>) {
        for approval in allPending where !panes.contains(approval.pane) {
            settle(approval.id, with: .deny(texts.paneClosed), approved: false)
        }
    }

    /// The app is quitting: nobody will answer.
    public func stop() {
        for approval in allPending { settle(approval.id, with: .deny(texts.unreachable), approved: false) }
    }

    @discardableResult
    private func settle(_ id: UUID, with decision: GuardDecision, approved: Bool) -> Bool {
        guard let index = queue.firstIndex(where: { $0.approval.id == id }) else { return false }
        let entry = queue.remove(at: index)
        if approved { allow(entry.request) } else { entry.reply(decision) }
        let remaining = pending(in: entry.approval.pane).count
        onChange?(.settled(entry.approval, approved: approved, remaining: remaining))
        return true
    }
}

/// Shows an approval change on the pane (spec F7.5): amber while it waits, a notification with workspace, command
/// and environment, and working again once nothing waits.
@MainActor
public struct HandleApprovalChange {
    private let notifier: any Notifier
    private let texts: StatusTexts

    public init(notifier: any Notifier, texts: StatusTexts) {
        self.notifier = notifier
        self.texts = texts
    }

    public func execute(_ change: AgentApprovalChange, in set: inout WorkspaceSet) {
        switch change {
        case .waiting(let approval): wait(approval, in: &set)
        case .settled(let approval, _, let remaining) where remaining == 0,
            .delegated(let approval, let remaining) where remaining == 0:
            update(approval.pane, in: &set) { $0.approvalSettled(in: approval.pane) }
        case .settled, .delegated, .blocked, .allowedByRule, .rememberedUnavailable: break
        }
    }

    private func wait(_ approval: PendingApproval, in set: inout WorkspaceSet) {
        update(approval.pane, in: &set) {
            $0.waitingForApproval(approval.subject, in: approval.pane, at: approval.since)
        }
        guard let owner = set.workspace(containing: approval.pane),
            let workspace = set.workspaces.first(where: { $0.id == owner }),
            let pane = workspace.panes.first(where: { $0.id == approval.pane })
        else { return }
        let reason = AttentionReason.approval(
            command: approval.subject.shortCommand, environment: approval.subject.environment.kind)
        notifier.notify(.make(reason, at: (workspace.name, pane.workingDirectory, pane.id), texts: texts))
    }

    private func update(_ pane: PaneID, in set: inout WorkspaceSet, _ transform: (Workspace) -> Workspace) {
        guard let owner = set.workspace(containing: pane) else { return }
        set = set.updating(owner, transform)
    }
}
