import Foundation

/// A review waiting for the user (spec F10).
public struct PendingReview: Equatable, Sendable {
    public let id: UUID
    public let pane: PaneID
    /// The integrating command as the agent wrote it.
    public let command: String
    /// nil when git could not tell what would be integrated; `problem` says why.
    public let changeSet: ReviewChangeSet?
    public let problem: String?
    /// When the first integrating command came.
    public let since: Date
    public let deadline: Date
    /// The guard already answered «still open»: a decision now reaches the agent as a message in its pane.
    public let isExpired: Bool

    public init(
        id: UUID, pane: PaneID, command: String, changeSet: ReviewChangeSet?, problem: String?, since: Date,
        deadline: Date, isExpired: Bool
    ) {
        self.id = id
        self.pane = pane
        self.command = command
        self.changeSet = changeSet
        self.problem = problem
        self.since = since
        self.deadline = deadline
        self.isExpired = isExpired
    }
}

public enum ReviewChange: Equatable, Sendable {
    /// Open the review pane and show the card.
    case waiting(PendingReview)
    case expired(PendingReview)
    /// A new command joined a review that had expired: its deadline is new.
    case rescheduled(PendingReview)
    /// Neovim closed without deciding: the card stays.
    case closed(PendingReview)
    case reopen(PendingReview)
    case decided(id: UUID, pane: PaneID)
    /// Type `text` into the agent's pane (the guard no longer waits).
    case deliver(text: String, pane: PaneID)
    case problem(pane: PaneID, message: String)
}

/// The reviews before integrating (spec F10): takes the guard's allowed calls that integrate, asks git what they
/// would integrate, and answers each waiting hook once: approved, sent back with comments, expired, cancelled,
/// pane closed or app stopping. After the guard's deadline the review stays open and its outcome is typed into the
/// agent's pane once the agent waits.
@MainActor
public final class IntegrationReviews: AllowedToolUseFollowUp {
    public var settings = ReviewSettings.standard
    public var onChange: ((ReviewChange) -> Void)?
    /// Whether the agent of a pane is waiting for the user (amber or stopped), so typing into it is safe.
    public var isAgentWaiting: (PaneID) -> Bool = { _ in false }
    /// The agent session running in a pane (final review): a late outcome goes only to the session that asked.
    public var sessionOf: (PaneID) -> String? = { _ in nil }

    /// The words, the user's home (for commands without a working directory) and the guard's deadline.
    public struct Context: Sendable {
        public let texts: ReviewTexts
        public let home: String
        public let timeout: TimeInterval

        public init(texts: ReviewTexts, home: String, timeout: TimeInterval) {
            self.texts = texts
            self.home = home
            self.timeout = timeout
        }
    }

    private let changes: any ReviewChanges
    private let drafts: any ReviewDrafts
    private let texts: ReviewTexts
    private let home: String
    private let timeout: TimeInterval

    private struct Waiter {
        let requestID: UUID
        let reply: @Sendable (GuardDecision) -> Void
    }

    private struct Entry {
        var review: PendingReview
        var waiters: [Waiter]
        var isReady: Bool
        /// Where git was asked: a command in another folder is another review.
        let directory: String
        /// The Neovim pane showing it, the only one whose `smalti review` counts.
        var editor: PaneID?
        /// The agent session that asked, for a late outcome.
        let session: String?
    }

    private struct Delivery {
        let text: String
        let session: String?
        var hasWarned = false
    }

    private struct DiffKey: Hashable {
        let root: String
        let base: String
        let head: String
    }

    private var entries: [Entry] = []
    private var approved: Set<DiffKey> = []
    private var deliveries: [PaneID: [Delivery]] = [:]
    private var lookups: [UUID: Task<Void, Never>] = [:]

    public init(changes: any ReviewChanges, drafts: any ReviewDrafts, context: Context) {
        self.changes = changes
        self.drafts = drafts
        texts = context.texts
        home = context.home
        timeout = context.timeout
    }

    public var allPending: [PendingReview] { entries.filter(\.isReady).map(\.review) }

    public func pending(in pane: PaneID) -> PendingReview? {
        entries.first { $0.isReady && $0.review.pane == pane }?.review
    }

    // MARK: - Taking requests

    public func takes(_ request: GuardRequest) -> Bool {
        guard settings.isEnabled, let command = request.use.command else { return false }
        if Self.decidesAReview(command, home: home) {
            request.reply(.deny(texts.selfReview))
            return true
        }
        guard let found = IntegrationCommands.first(in: command, settings: settings, home: home) else { return false }
        let waiter = Waiter(requestID: request.id, reply: request.reply)
        let directory = Self.directory(found.directory, cwd: request.use.cwd ?? home)
        if let index = entries.firstIndex(where: { $0.review.pane == request.pane && $0.directory == directory }) {
            join(index, waiter, at: request.receivedAt)
            return true
        }
        let review = PendingReview(
            id: request.id, pane: request.pane, command: found.text, changeSet: nil, problem: nil,
            since: request.receivedAt, deadline: request.receivedAt.addingTimeInterval(timeout), isExpired: false)
        entries.append(
            Entry(
                review: review, waiters: [waiter], isReady: false, directory: directory,
                session: sessionOf(request.pane)))
        let id = request.id
        lookups[id] = Task { [changes, settings] in
            let result: Result<ReviewChangeSet, ReviewChangesError>
            do throws(ReviewChangesError) {
                result = .success(try await changes.changes(in: directory, baseBranches: settings.baseBranches))
            } catch {
                result = .failure(error)
            }
            self.resolve(id, result)
        }
        return true
    }

    public func holds(_ use: ToolUse) -> Bool {
        guard settings.isEnabled, let command = use.command else { return false }
        return IntegrationCommands.first(in: command, settings: settings, home: home) != nil
    }

    /// `smalti review …` (or `$SMALTI_CLI review …`) run by the agent: only Neovim's review pane may say it.
    private static func decidesAReview(_ command: String, home: String) -> Bool {
        ShellCommandLine.commands(in: command, home: home).contains { simple in
            guard let program = simple.program, simple.arguments.first == "review" else { return false }
            return program == "smalti" || program.contains("SMALTI_CLI")
        }
    }

    /// Lets the git lookups started so far finish (tests and the app's shutdown).
    func lookupsFinished() async {
        for task in lookups.values { await task.value }
    }

    private func join(_ index: Int, _ waiter: Waiter, at date: Date) {
        entries[index].waiters.append(waiter)
        guard entries[index].review.isExpired else { return }
        entries[index].review = entries[index].review.reopened(deadline: date.addingTimeInterval(timeout))
        onChange?(.rescheduled(entries[index].review))
    }

    private static func directory(_ option: String?, cwd: String) -> String {
        guard let option else { return cwd }
        return option.hasPrefix("/") ? option : cwd + "/" + option
    }

    private func resolve(_ id: UUID, _ result: Result<ReviewChangeSet, ReviewChangesError>) {
        lookups[id] = nil
        guard let index = entries.firstIndex(where: { $0.review.id == id }) else { return }
        switch result {
        case .success(let set) where set.isEmpty || approved.contains(Self.key(set)):
            finish(index, with: .allow)
        case .success(let set):
            ready(index, changeSet: set, problem: nil)
        case .failure(.notARepository):
            finish(index, with: .allow)
        case .failure(.noBaseBranch(let tried)):
            ready(index, changeSet: nil, problem: texts.noBase(["branches": tried.joined(separator: ", ")]))
        case .failure(.gitFailed(let operation, let reason)):
            ready(index, changeSet: nil, problem: texts.gitFailed(["operation": operation, "reason": reason]))
        }
    }

    private func ready(_ index: Int, changeSet: ReviewChangeSet?, problem: String?) {
        let review = entries[index].review
        entries[index].review = PendingReview(
            id: review.id, pane: review.pane, command: review.command, changeSet: changeSet, problem: problem,
            since: review.since, deadline: review.deadline, isExpired: false)
        entries[index].isReady = true
        onChange?(.waiting(entries[index].review))
    }

    private static func key(_ set: ReviewChangeSet) -> DiffKey {
        DiffKey(root: set.root, base: set.baseRevision, head: set.headRevision)
    }

    // MARK: - Deciding

    /// False when no review with this id waits (decided, dropped, or never was).
    @discardableResult
    public func approve(_ id: UUID) -> Bool {
        guard let index = readyIndex(id) else { return false }
        if let set = entries[index].review.changeSet { approved.insert(Self.key(set)) }
        let review = entries[index].review
        decide(index, .allow, late: texts.approvedLate(["command": review.command]))
        return true
    }

    @discardableResult
    public func submit(_ id: UUID) -> Bool {
        guard let index = readyIndex(id) else { return false }
        let review = entries[index].review
        let (text, keepsDraft) = promptText(for: review)
        decide(index, .deny(text), late: text, keepsDraft: keepsDraft)
        return true
    }

    /// The review's Neovim pane, the only one whose `smalti review` decides it.
    public func editorOpened(_ pane: PaneID, for id: UUID) {
        guard let index = readyIndex(id) else { return }
        entries[index].editor = pane
    }

    /// A decision from `smalti review`: applied only when it comes from the review's own Neovim pane.
    @discardableResult
    public func handle(_ request: ReviewActionRequest) -> Bool {
        guard let index = readyIndex(request.id), let editor = entries[index].editor, request.pane == editor else {
            return false
        }
        switch request.action {
        case .submit: submit(request.id)
        case .approve: approve(request.id)
        case .close: close(request.id)
        }
        return true
    }

    public func close(_ id: UUID) {
        guard let index = readyIndex(id) else { return }
        onChange?(.closed(entries[index].review))
    }

    public func reopen(_ id: UUID) {
        guard let index = readyIndex(id) else { return }
        onChange?(.reopen(entries[index].review))
    }

    private func readyIndex(_ id: UUID) -> Int? {
        entries.firstIndex { $0.isReady && $0.review.id == id }
    }

    /// The prompt, and whether the draft must stay because some comments could not be kept anywhere else.
    private func promptText(for review: PendingReview) -> (String, Bool) {
        let rejected = texts.rejectedWithoutComments(["command": review.command])
        let draft: ReviewDraft?
        do {
            draft = try drafts.read(review.id)
        } catch {
            onChange?(.problem(pane: review.pane, message: texts.unreadableDraft(["reason": error.detail])))
            return (rejected, false)
        }
        guard let draft, !draft.comments.isEmpty, let set = review.changeSet else { return (rejected, false) }
        let input = ReviewPromptInput(command: review.command, changeSet: set, comments: draft.comments)
        let prompt = ReviewPrompt.compose(input, overflowPath: drafts.overflowPath(for: review.id), texts: texts)
        guard let overflow = prompt.overflow else { return (prompt.text, false) }
        do {
            try drafts.writeOverflow(overflow, for: review.id)
            return (prompt.text, false)
        } catch {
            onChange?(.problem(pane: review.pane, message: texts.overflowUnwritable(["reason": error.detail])))
            return (ReviewPrompt.compose(input, overflowPath: nil, texts: texts).text, true)
        }
    }

    /// Answers the waiting hooks, or, past the deadline, queues `late` for the agent's pane.
    private func decide(_ index: Int, _ decision: GuardDecision, late: String, keepsDraft: Bool = false) {
        let review = entries[index].review
        if review.isExpired {
            deliveries[review.pane, default: []].append(Delivery(text: late, session: entries[index].session))
            finish(index, with: nil, keepsDraft: keepsDraft)
            if isAgentWaiting(review.pane) { agentWaiting(in: review.pane) }
        } else {
            finish(index, with: decision, keepsDraft: keepsDraft)
        }
    }

    private func finish(_ index: Int, with decision: GuardDecision?, keepsDraft: Bool = false) {
        let entry = entries.remove(at: index)
        if let decision { for waiter in entry.waiters { waiter.reply(decision) } }
        guard entry.isReady else { return }
        if !keepsDraft { drafts.remove(entry.review.id) }
        onChange?(.decided(id: entry.review.id, pane: entry.review.pane))
    }

    // MARK: - Time and things going away

    @discardableResult
    public func expire(now: Date) -> Date? {
        for index in entries.indices where entries[index].isReady && !entries[index].review.isExpired {
            guard entries[index].review.deadline <= now else { continue }
            let review = entries[index].review
            for waiter in entries[index].waiters {
                waiter.reply(.deny(texts.stillOpen(["command": review.command])))
            }
            entries[index].waiters = []
            entries[index].review = review.expired()
            onChange?(.expired(entries[index].review))
        }
        return nextDeadline
    }

    /// The nearest deadline of a review the guard still waits on, for the app's timer.
    public var nextDeadline: Date? {
        entries.filter { $0.isReady && !$0.review.isExpired }.map(\.review.deadline).min()
    }

    /// Types the pane's late outcomes, only into the session that asked; for another session they stay, and the
    /// user is told once.
    public func agentWaiting(in pane: PaneID) {
        guard var queued = deliveries.removeValue(forKey: pane) else { return }
        let current = sessionOf(pane)
        for index in queued.indices where queued[index].session != nil && queued[index].session != current {
            guard !queued[index].hasWarned else { continue }
            queued[index].hasWarned = true
            onChange?(.problem(pane: pane, message: texts.otherSession))
        }
        let (now, later) = (
            queued.filter { $0.session == nil || $0.session == current },
            queued.filter { $0.session != nil && $0.session != current }
        )
        if !later.isEmpty { deliveries[pane] = later }
        for delivery in now { onChange?(.deliver(text: delivery.text, pane: pane)) }
    }

    /// The hook went away (Claude cancelled the tool); with nobody left waiting, the review closes.
    public func cancel(_ requestID: UUID) {
        guard let index = entries.firstIndex(where: { $0.waiters.contains { $0.requestID == requestID } }) else {
            return
        }
        entries[index].waiters.removeAll { $0.requestID == requestID }
        guard entries[index].waiters.isEmpty, !entries[index].review.isExpired else { return }
        // Review 2: Claude stopped waiting, not the user: the review stays open as if its deadline had passed, with
        // its draft, and its outcome reaches the agent once it waits. Before git answered there is nothing to keep.
        guard entries[index].isReady else { return finish(index, with: nil) }
        entries[index].review = entries[index].review.expired()
        onChange?(.expired(entries[index].review))
    }

    public func paneClosed(_ pane: PaneID) {
        deliveries[pane] = nil
        while let index = entries.firstIndex(where: { $0.review.pane == pane }) {
            finish(index, with: .deny(texts.rejectedWithoutComments(["command": entries[index].review.command])))
        }
    }

    /// The app is quitting: nobody will answer.
    public func stop() {
        for task in lookups.values { task.cancel() }
        while !entries.isEmpty {
            finish(0, with: .deny(texts.rejectedWithoutComments(["command": entries[0].review.command])))
        }
    }
}

extension PendingReview {
    fileprivate func expired() -> PendingReview {
        PendingReview(
            id: id, pane: pane, command: command, changeSet: changeSet, problem: problem, since: since,
            deadline: deadline, isExpired: true)
    }

    fileprivate func reopened(deadline: Date) -> PendingReview {
        PendingReview(
            id: id, pane: pane, command: command, changeSet: changeSet, problem: problem, since: since,
            deadline: deadline, isExpired: false)
    }
}
