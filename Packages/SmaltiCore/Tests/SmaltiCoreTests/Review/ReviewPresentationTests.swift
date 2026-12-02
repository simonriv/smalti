import Foundation
import SmaltiCore
import SmaltiCoreTestSupport
import Testing

/// Spec F10: the agent's pane while its integration waits for a review: amber, the header, the notification, the
/// card and ⌘K.
@MainActor
@Suite("Review presentation")
struct ReviewPresentationTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func agentSet() -> WorkspaceSet {
        let pane = Pane(id: PaneID(), workingDirectory: SessionFixtures.directory("/p/web"))
        let workspace = Workspace.empty(
            name: "rizaria", rootDirectory: SessionFixtures.directory("/p"), layout: DwindleLayout()
        ).adding(pane)
        let set = WorkspaceSet(first: workspace)
        return set.updating(set.activeID) {
            $0.applying(AgentEvent(pane: pane.id, hook: .preToolUse, at: t0, sessionID: "s1")).0
        }
    }

    private static let changeSet = ReviewChangeSet(
        root: "/p/web", headBranch: "feature/x", baseBranch: "develop", baseRevision: "b", headRevision: "h",
        files: [ChangedFile(path: "a", status: .modified), ChangedFile(path: "b", status: .added)], uncommittedCount: 0)

    private func review(
        in pane: PaneID, changeSet: ReviewChangeSet? = changeSet, problem: String? = nil, isExpired: Bool = false
    ) -> PendingReview {
        PendingReview(
            id: UUID(), pane: pane, command: "git push origin feature/x", changeSet: changeSet, problem: problem,
            since: t0, deadline: t0.addingTimeInterval(600), isExpired: isExpired)
    }

    // MARK: - The agent waits

    @Test func awaitingReviewWaitsAndAsksForAttention() {
        let session = AgentSession(harness: .claude, sessionID: "s1", title: nil, state: .working, startedAt: t0)

        let transition = session.awaitingReview(command: "git push", at: t0)

        #expect(transition.session.state == .waiting(since: t0, reason: .review(command: "git push")))
        #expect(transition.attention == .review(command: "git push"))
    }

    @Test func reviewSettledGoesBackToWorking() {
        let waiting = AgentSession(harness: .claude, sessionID: "s1", title: nil, state: .working, startedAt: t0)
            .awaitingReview(command: "git push", at: t0).session

        #expect(waiting.reviewSettled().state == .working)
    }

    @Test func reviewSettledLeavesAnotherWaitAlone() {
        let session = AgentSession(
            harness: .claude, sessionID: "s1", title: nil, state: .waiting(since: t0, reason: .turnFinished),
            startedAt: t0)

        #expect(session.reviewSettled().state == .waiting(since: t0, reason: .turnFinished))
    }

    @Test func headerSaysItWaitsForTheReview() throws {
        var set = agentSet()
        let pane = set.active.panes[0].id
        HandleReviewChange(notifier: RecordingNotifier(), texts: .spanish).execute(
            .waiting(review(in: pane)), in: &set)

        let content = PaneHeaderContent(
            set.active.panes[0], index: 1,
            context: HeaderContext(
                keymap: .standard, home: try WorkingDirectory(path: "/Users/s"), now: t0.addingTimeInterval(125),
                texts: .spanish))

        #expect(content.detail == HeaderDetail(text: "espera tu revisión · 2m", tone: .waiting))
    }

    @Test func waitingNotifies() {
        let notifier = RecordingNotifier()
        var set = agentSet()

        HandleReviewChange(notifier: notifier, texts: .spanish).execute(
            .waiting(review(in: set.active.panes[0].id)), in: &set)

        #expect(set.active.panes[0].agent?.state.kind == .waiting)
        #expect(notifier.delivered.map(\.body) == ["Revisión: `git push origin feature/x`"])
    }

    @Test func decidedGoesBackToWorking() {
        var set = agentSet()
        let pending = review(in: set.active.panes[0].id)
        let handle = HandleReviewChange(notifier: RecordingNotifier(), texts: .spanish)
        handle.execute(.waiting(pending), in: &set)

        handle.execute(.decided(id: pending.id, pane: pending.pane), in: &set)

        #expect(set.active.panes[0].agent?.state == .working)
    }

    @Test func expiredLetsTheAgentGoOn() {
        var set = agentSet()
        let pending = review(in: set.active.panes[0].id)
        let handle = HandleReviewChange(notifier: RecordingNotifier(), texts: .spanish)
        handle.execute(.waiting(pending), in: &set)

        handle.execute(.expired(pending), in: &set)

        #expect(set.active.panes[0].agent?.state == .working)
    }

    @Test func rescheduledWaitsAgainWithoutNotifying() {
        let notifier = RecordingNotifier()
        var set = agentSet()
        let pending = review(in: set.active.panes[0].id)
        let handle = HandleReviewChange(notifier: notifier, texts: .spanish)

        handle.execute(.rescheduled(pending), in: &set)

        #expect(set.active.panes[0].agent?.state.kind == .waiting)
        #expect(notifier.delivered.isEmpty)
    }

    // MARK: - The card

    private func card(_ pending: PendingReview, now: Date? = nil, hasEditor: Bool = true) -> ReviewCardContent {
        ReviewCardContent(
            review: pending, context: .init(workspace: "rizaria", keys: .standard, hasEditor: hasEditor),
            now: now ?? t0, texts: .spanish)
    }

    @Test func cardWithoutNeovimSaysHowToDecide() {
        #expect(
            card(review(in: PaneID()), hasEditor: false).note
                == "No hay Neovim 0.10 o posterior: decide con ⇧⌘↩ o ⇧⌘⎋.")
    }

    @Test func cardSummarizesTheChange() {
        let content = card(review(in: PaneID()))

        #expect(content.title == "Revisión antes de integrar")
        #expect(content.summary == "feature/x → develop · 2 archivos")
        #expect(content.command == "git push origin feature/x")
    }

    @Test func cardFooterNamesTheKeysAndTheDeadline() {
        let content = card(review(in: PaneID()), now: t0.addingTimeInterval(1))

        #expect(content.footer == "⇧⌘↩ aprobar   ⇧⌘⎋ enviar comentarios   vence en 10 min")
    }

    @Test func cardEndingIsTheDeadline() {
        #expect(card(review(in: PaneID()), now: t0.addingTimeInterval(1)).ending == "vence en 10 min")
    }

    @Test func expiredCardSaysWhereTheOutcomeGoes() {
        let content = card(review(in: PaneID(), isExpired: true))

        #expect(content.footer.hasSuffix("llega a Claude cuando espere"))
    }

    @Test func cardShowsTheProblemWhenGitCouldNotTell() {
        let content = card(review(in: PaneID(), changeSet: nil, problem: "No existe ninguna rama base (develop)."))

        #expect(content.summary == "No existe ninguna rama base (develop).")
    }

    @Test func cardNotesUncommittedFiles() {
        let set = ReviewChangeSet(
            root: "/p", headBranch: "x", baseBranch: "main", baseRevision: "b", headRevision: "h",
            files: [ChangedFile(path: "a", status: .modified)], uncommittedCount: 3)

        #expect(card(review(in: PaneID(), changeSet: set)).note == "3 archivos sin commit no entran en la revisión")
    }

    // MARK: - ⌘K

    @Test func reviewCommandsRoundTrip() {
        let id = UUID()

        #expect(CommandID.reviewApprove(id: id).review == .approve(id))
        #expect(CommandID.reviewSubmit(id: id).review == .submit(id))
        #expect(CommandID.reviewReopen(id: id).review == .reopen(id))
        #expect(CommandID.guardApprove(id: id).review == nil)
    }

    @Test func reviewCommandsAreNeverCurrent() {
        var state = CatalogState(workspaces: agentSet(), integrations: [:])
        state.pendingReviews = [ReviewEntry(review: review(in: PaneID()), workspace: "rizaria", isEditorOpen: false)]

        let reviews = CommandCatalog.commands(for: state, keymap: .standard, layouts: .standard, texts: .spanish)
            .filter { $0.id.review != nil }

        #expect(reviews.count == 3)
        #expect(reviews.allSatisfy { !$0.isCurrent })
    }

    @Test func paletteDoesNotReopenAnOpenReview() {
        var state = CatalogState(workspaces: agentSet(), integrations: [:])
        state.pendingReviews = [ReviewEntry(review: review(in: PaneID()), workspace: "rizaria", isEditorOpen: true)]

        let titles = CommandCatalog.commands(for: state, keymap: .standard, layouts: .standard, texts: .spanish)
            .map(\.title)

        #expect(!titles.contains { $0.hasPrefix("Reabrir revisión") })
        #expect(titles.contains { $0.hasPrefix("Aprobar revisión") })
    }

    @Test func paletteListsThreeCommandsPerReview() {
        let pending = review(in: PaneID())
        var state = CatalogState(workspaces: agentSet(), integrations: [:])
        state.pendingReviews = [ReviewEntry(review: pending, workspace: "rizaria", isEditorOpen: false)]

        let titles = CommandCatalog.commands(
            for: state, keymap: .standard, layouts: .standard, texts: .spanish
        ).filter { $0.group == .approvals }.map(\.title)

        #expect(
            titles == [
                "Aprobar revisión de “git push origin feature/x” en rizaria",
                "Enviar revisión de “git push origin feature/x” en rizaria",
                "Reabrir revisión de “git push origin feature/x” en rizaria",
            ])
    }
}

/// Review 2 (C1, I2): text is typed into an agent only when it waits for a prompt.
@Suite("Typing into a waiting agent")
struct TypedMessageTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let subject = ApprovalSubject(command: "terraform destroy", findings: [])

    @Test func finishedTurnTakesAMessage() {
        #expect(AgentState.waiting(since: t0, reason: .turnFinished).acceptsTypedMessage)
    }

    @Test func notificationWaitTakesAMessage() {
        #expect(AgentState.waiting(since: t0, reason: .attention("idle")).acceptsTypedMessage)
    }

    @Test(arguments: [
        AgentState.waiting(since: Date(timeIntervalSince1970: 0), reason: .permission("rm")),
        .waiting(since: Date(timeIntervalSince1970: 0), reason: .review(command: "git push")),
        .working, .stopped, .failed(since: Date(timeIntervalSince1970: 0), message: "x"),
    ])
    func otherStatesDoNot(_ state: AgentState) {
        #expect(!state.acceptsTypedMessage)
    }

    @Test func approvalWaitDoesNot() {
        #expect(!AgentState.waiting(since: t0, reason: .approval(subject)).acceptsTypedMessage)
    }
}
