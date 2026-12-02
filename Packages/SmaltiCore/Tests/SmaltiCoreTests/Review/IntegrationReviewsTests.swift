import Foundation
import SmaltiCoreTestSupport
import Testing

@testable import SmaltiCore

/// Spec F10: holding integration commands until the user reviews them.
@MainActor
@Suite("Integration reviews")
struct IntegrationReviewsTests {
    private let pane = PaneID()
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let changes = FakeReviewChanges()
    private let drafts = InMemoryReviewDrafts()
    private let log = ChangeLog()

    final class ChangeLog {
        var items: [ReviewChange] = []
    }

    private static func changeSet(
        head: String = "h1", files: [ChangedFile] = [ChangedFile(path: "a", status: .modified)]
    )
        -> ReviewChangeSet
    {
        ReviewChangeSet(
            root: "/repo", headBranch: "feature/x", baseBranch: "develop", baseRevision: "b0", headRevision: head,
            files: files, uncommittedCount: 0)
    }

    private func reviews(enabled: Bool = true) -> IntegrationReviews {
        let reviews = IntegrationReviews(
            changes: changes, drafts: drafts, context: .init(texts: .spanish, home: "/Users/u", timeout: 600))
        reviews.settings = ReviewSettings(isEnabled: enabled, baseBranches: ["develop"], commands: [])
        reviews.onChange = { [log] in log.items.append($0) }
        return reviews
    }

    private func request(
        _ command: String = "git push", cwd: String = "/repo", pane: PaneID? = nil, at seconds: Double = 0,
        replies: ReplyLog
    ) -> GuardRequest {
        GuardRequest(
            id: UUID(), pane: pane ?? self.pane, use: ToolUse(tool: "Bash", command: command, cwd: cwd),
            environmentHosts: [], localVerdict: .allow, receivedAt: t0.addingTimeInterval(seconds),
            reply: { replies.record($0) })
    }

    /// Takes the request and lets the git lookup finish.
    @discardableResult
    private func take(_ request: GuardRequest, in reviews: IntegrationReviews) async -> Bool {
        let taken = reviews.takes(request)
        await reviews.lookupsFinished()
        return taken
    }

    private func waitingReview(_ reviews: IntegrationReviews, replies: ReplyLog) async -> PendingReview? {
        changes.set(.success(Self.changeSet()), for: "/repo")
        await take(request(replies: replies), in: reviews)
        return reviews.pending(in: pane)
    }

    // MARK: - Taking requests

    @Test func disabledTakesNothing() async {
        let replies = ReplyLog()
        let reviews = reviews(enabled: false)

        #expect(await take(request(replies: replies), in: reviews) == false)
        #expect(changes.directories.isEmpty)
    }

    @Test func otherCommandsAreNotTaken() async {
        let replies = ReplyLog()

        #expect(await take(request("git status", replies: replies), in: reviews()) == false)
    }

    @Test func emptyChangeSetIsAllowed() async {
        let replies = ReplyLog()
        let reviews = reviews()
        changes.set(.success(Self.changeSet(files: [])), for: "/repo")

        #expect(await take(request(replies: replies), in: reviews))
        #expect(replies.all == [.allow])
        #expect(reviews.allPending.isEmpty)
    }

    @Test func outsideARepositoryIsAllowed() async {
        let replies = ReplyLog()

        await take(request(replies: replies), in: reviews())

        #expect(replies.all == [.allow])
    }

    @Test func gitDirectoryOptionIsResolvedAgainstTheWorkingDirectory() async {
        let replies = ReplyLog()

        await take(request("git -C ../app push", cwd: "/work/web", replies: replies), in: reviews())

        #expect(changes.directories == ["/work/web/../app"])
    }

    @Test func missingBaseWaitsWithAProblem() async {
        let replies = ReplyLog()
        let reviews = reviews()
        changes.set(.failure(.noBaseBranch(tried: ["develop", "main"])), for: "/repo")

        await take(request(replies: replies), in: reviews)

        #expect(replies.all.isEmpty)
        #expect(reviews.pending(in: pane)?.changeSet == nil)
        #expect(reviews.pending(in: pane)?.problem == "No existe ninguna rama base (develop, main).")
    }

    @Test func changesWaitForTheUser() async {
        let replies = ReplyLog()
        let reviews = reviews()

        let pending = await waitingReview(reviews, replies: replies)

        #expect(replies.all.isEmpty)
        #expect(pending?.command == "git push")
        #expect(pending?.deadline == t0.addingTimeInterval(600))
        #expect(log.items == pending.map { [.waiting($0)] })
    }

    // MARK: - Deciding

    @Test func approveLetsTheCommandThrough() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let pending = await waitingReview(reviews, replies: replies)

        reviews.approve(pending?.id ?? UUID())

        #expect(replies.all == [.allow])
        #expect(reviews.allPending.isEmpty)
    }

    @Test func approvedDiffPassesTheNextCommand() async {
        let replies = ReplyLog()
        let reviews = reviews()
        reviews.approve(await waitingReview(reviews, replies: replies)?.id ?? UUID())
        let next = ReplyLog()

        await take(request("gh pr merge 3", replies: next), in: reviews)

        #expect(next.all == [.allow])
    }

    @Test func newCommitAsksAgain() async {
        let replies = ReplyLog()
        let reviews = reviews()
        reviews.approve(await waitingReview(reviews, replies: replies)?.id ?? UUID())
        changes.set(.success(Self.changeSet(head: "h2")), for: "/repo")
        let next = ReplyLog()

        await take(request(replies: next), in: reviews)

        #expect(next.all.isEmpty)
        #expect(reviews.pending(in: pane) != nil)
    }

    @Test func submitSendsTheCommentsAsOnePrompt() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        let comments = [
            ReviewComment(path: "a.swift", side: .head, lines: 1...1, quote: ["x"], text: "uno"),
            ReviewComment(path: "b.swift", side: .head, lines: 2...3, quote: ["y", "z"], text: "dos"),
        ]
        drafts.drafts[id] = ReviewDraft(id: id, comments: comments)
        let expected = ReviewPrompt.compose(
            ReviewPromptInput(command: "git push", changeSet: Self.changeSet(), comments: comments),
            overflowPath: drafts.overflowPath(for: id), texts: .spanish
        ).text

        reviews.submit(id)

        #expect(replies.all == [.deny(expected)])
        #expect(drafts.removed == [id])
    }

    @Test func submitWithoutCommentsRejects() async {
        let replies = ReplyLog()
        let reviews = reviews()

        reviews.submit(await waitingReview(reviews, replies: replies)?.id ?? UUID())

        #expect(replies.all == [.deny(ReviewTexts.spanish.rejectedWithoutComments(["command": "git push"]))])
    }

    @Test func unreadableDraftRejectsAndSaysWhy() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        drafts.readFailure = .unreadable(path: "/d.json", reason: "JSON")

        reviews.submit(id)

        #expect(replies.all == [.deny(ReviewTexts.spanish.rejectedWithoutComments(["command": "git push"]))])
        #expect(
            log.items.contains(
                .problem(
                    pane: pane, message: "No se pudieron leer los comentarios (/d.json: JSON): se rechazó sin ellos.")))
    }

    @Test func overflowIsWrittenForTheClaudeToRead() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        drafts.drafts[id] = ReviewDraft(
            id: id,
            comments: (1...300).map {
                ReviewComment(
                    path: "f\($0)", side: .head, lines: 1...1, quote: [], text: String(repeating: "x", count: 1_000))
            })

        reviews.submit(id)

        #expect(drafts.overflows[id]?.isEmpty == false)
    }

    @Test func secondCommandWaitsForTheSameDecision() async {
        let first = ReplyLog()
        let second = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: first)?.id ?? UUID()

        await take(request("gh pr merge 1", replies: second), in: reviews)
        reviews.approve(id)

        #expect(first.all == [.allow])
        #expect(second.all == [.allow])
        #expect(log.items.filter { if case .waiting = $0 { true } else { false } }.count == 1)
    }

    @Test func closeKeepsTheReviewWaiting() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()

        reviews.close(id)

        #expect(replies.all.isEmpty)
        #expect(reviews.pending(in: pane)?.id == id)
    }

    @Test func reopenAnnouncesTheReview() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let pending = await waitingReview(reviews, replies: replies)

        reviews.reopen(pending?.id ?? UUID())

        #expect(log.items.last.map { if case .reopen = $0 { true } else { false } } == true)
    }

    // MARK: - Deadline

    @Test func expiryDeniesButKeepsTheReviewOpen() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()

        reviews.expire(now: t0.addingTimeInterval(600))

        #expect(replies.all == [.deny(ReviewTexts.spanish.stillOpen(["command": "git push"]))])
        #expect(reviews.pending(in: pane)?.isExpired == true)
        #expect(reviews.pending(in: pane)?.id == id)
    }

    @Test func nextDeadlineIsTheOpenReviewsOne() async {
        let replies = ReplyLog()
        let reviews = reviews()
        _ = await waitingReview(reviews, replies: replies)

        #expect(reviews.nextDeadline == t0.addingTimeInterval(600))
    }

    @Test func expiredReviewHasNoDeadline() async {
        let replies = ReplyLog()
        let reviews = reviews()
        _ = await waitingReview(reviews, replies: replies)

        reviews.expire(now: t0.addingTimeInterval(600))

        #expect(reviews.nextDeadline == nil)
    }

    @Test func beforeTheDeadlineNothingExpires() async {
        let replies = ReplyLog()
        let reviews = reviews()
        _ = await waitingReview(reviews, replies: replies)

        let next = reviews.expire(now: t0.addingTimeInterval(599))

        #expect(replies.all.isEmpty)
        #expect(next == t0.addingTimeInterval(600))
    }

    @Test func lateSubmitWaitsForTheAgent() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        drafts.drafts[id] = ReviewDraft(
            id: id, comments: [ReviewComment(path: "a", side: .head, lines: 1...1, quote: [], text: "t")])
        reviews.expire(now: t0.addingTimeInterval(600))
        reviews.isAgentWaiting = { _ in false }

        reviews.submit(id)

        #expect(log.items.contains { if case .deliver = $0 { true } else { false } } == false)
    }

    @Test func lateSubmitIsDeliveredOnceWhenTheAgentWaits() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        drafts.drafts[id] = ReviewDraft(
            id: id, comments: [ReviewComment(path: "a", side: .head, lines: 1...1, quote: [], text: "t")])
        reviews.expire(now: t0.addingTimeInterval(600))
        reviews.submit(id)

        reviews.agentWaiting(in: pane)
        reviews.agentWaiting(in: pane)

        #expect(log.items.filter { if case .deliver = $0 { true } else { false } }.count == 1)
    }

    @Test func lateSubmitIsDeliveredAtOnceWhenTheAgentAlreadyWaits() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        reviews.expire(now: t0.addingTimeInterval(600))
        reviews.isAgentWaiting = { _ in true }

        reviews.submit(id)

        #expect(
            log.items.last
                == .deliver(text: ReviewTexts.spanish.rejectedWithoutComments(["command": "git push"]), pane: pane))
    }

    @Test func lateApprovalTellsTheAgentAndRemembersTheDiff() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        reviews.expire(now: t0.addingTimeInterval(600))
        reviews.isAgentWaiting = { _ in true }
        reviews.approve(id)
        let next = ReplyLog()

        await take(request(replies: next), in: reviews)

        #expect(
            log.items.contains(
                .deliver(text: "Revisión aprobada en Smalti: puedes continuar con `git push`.", pane: pane)))
        #expect(next.all == [.allow])
    }

    @Test func newCommandAfterExpiryJoinsTheOpenReview() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        reviews.expire(now: t0.addingTimeInterval(600))
        let retry = ReplyLog()

        await take(request(at: 700, replies: retry), in: reviews)
        reviews.approve(id)

        #expect(retry.all == [.allow])
        #expect(reviews.allPending.isEmpty)
    }

    @Test func retryAfterExpiryAnnouncesItsDeadline() async {
        let replies = ReplyLog()
        let reviews = reviews()
        _ = await waitingReview(reviews, replies: replies)
        reviews.expire(now: t0.addingTimeInterval(600))
        let retry = ReplyLog()

        await take(request(at: 700, replies: retry), in: reviews)

        #expect(log.items.last.map { if case .rescheduled = $0 { true } else { false } } == true)
        #expect(reviews.expire(now: t0.addingTimeInterval(1_299)) == t0.addingTimeInterval(1_300))
    }

    @Test func retryAfterExpiryExpiresAgain() async {
        let replies = ReplyLog()
        let reviews = reviews()
        _ = await waitingReview(reviews, replies: replies)
        reviews.expire(now: t0.addingTimeInterval(600))
        let retry = ReplyLog()
        await take(request(at: 700, replies: retry), in: reviews)

        reviews.expire(now: t0.addingTimeInterval(1_300))

        #expect(retry.all == [.deny(ReviewTexts.spanish.stillOpen(["command": "git push"]))])
    }

    @Test func cancellingARetryAfterExpiryKeepsTheReview() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        reviews.expire(now: t0.addingTimeInterval(600))
        let retry = ReplyLog()
        let again = request(at: 700, replies: retry)
        await take(again, in: reviews)

        reviews.cancel(again.id)

        #expect(reviews.pending(in: pane)?.id == id)
        #expect(reviews.pending(in: pane)?.isExpired == true)
        #expect(drafts.removed.isEmpty)
    }

    @Test func otherRepositoryGetsItsOwnReview() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        changes.set(.success(Self.changeSet(files: [ChangedFile(path: "b", status: .added)])), for: "/other")
        let other = ReplyLog()

        await take(request(cwd: "/other", replies: other), in: reviews)
        reviews.approve(id)

        #expect(replies.all == [.allow])
        #expect(other.all.isEmpty)
        #expect(changes.directories == ["/repo", "/other"])
    }

    @Test func unwritableOverflowKeepsTheDraftAndSaysSo() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        drafts.drafts[id] = ReviewDraft(
            id: id,
            comments: (1...300).map {
                ReviewComment(
                    path: "f\($0)", side: .head, lines: 1...1, quote: [], text: String(repeating: "x", count: 1_000))
            })
        drafts.writeFailure = .unwritable(path: "/o.md", reason: "full")

        reviews.submit(id)

        guard case .deny(let text) = replies.all.first else {
            Issue.record("not denied")
            return
        }
        #expect(!text.contains("/o.md"))
        #expect(!text.contains("overflow"))
        #expect(drafts.removed.isEmpty)
        #expect(
            log.items.contains(
                .problem(pane: pane, message: ReviewTexts.spanish.overflowUnwritable(["reason": "/o.md: full"]))))
    }

    // MARK: - Who may decide

    @Test func agentCannotRunTheReviewCommand() async {
        let replies = ReplyLog()

        await take(request("smalti review approve --id 1", replies: replies), in: reviews())

        #expect(replies.all == [.deny(ReviewTexts.spanish.selfReview)])
    }

    @Test func agentCannotRunTheReviewCommandThroughTheVariable() async {
        let replies = ReplyLog()

        await take(request("\"$SMALTI_CLI\" review submit --id 1", replies: replies), in: reviews())

        #expect(replies.all == [.deny(ReviewTexts.spanish.selfReview)])
    }

    @Test func editorActionIsApplied() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        let editor = PaneID()
        reviews.editorOpened(editor, for: id)

        let applied = reviews.handle(ReviewActionRequest(id: id, action: .approve, pane: editor))

        #expect(applied)
        #expect(replies.all == [.allow])
    }

    @Test func actionFromAnotherPaneIsIgnored() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        reviews.editorOpened(PaneID(), for: id)

        let applied = reviews.handle(ReviewActionRequest(id: id, action: .approve, pane: pane))

        #expect(!applied)
        #expect(replies.all.isEmpty)
    }

    @Test func actionWithoutAnEditorIsIgnored() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()

        let applied = reviews.handle(ReviewActionRequest(id: id, action: .submit, pane: nil))

        #expect(!applied)
        #expect(replies.all.isEmpty)
    }

    // MARK: - Mutation (review 1)

    @Test func lateSubmitWithoutBeingToldWaitsForTheAgent() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        reviews.expire(now: t0.addingTimeInterval(600))

        reviews.submit(id)

        #expect(!log.items.contains { if case .deliver = $0 { true } else { false } })
    }

    @Test func anotherPanesReviewIsNotThisPanes() async {
        let replies = ReplyLog()
        let reviews = reviews()
        _ = await waitingReview(reviews, replies: replies)

        #expect(reviews.pending(in: PaneID()) == nil)
    }

    @Test func nothingIsPendingBeforeGitAnswers() {
        let replies = ReplyLog()
        let reviews = reviews()
        changes.set(.success(Self.changeSet()), for: "/repo")

        _ = reviews.takes(request(replies: replies))

        #expect(reviews.allPending.isEmpty)
        #expect(reviews.pending(in: pane) == nil)
    }

    @Test func selfReviewIsTakenSoNothingElseAnswers() async {
        let replies = ReplyLog()

        #expect(await take(request("smalti review approve --id 1", replies: replies), in: reviews()))
    }

    @Test func joiningCommandIsTaken() async {
        let first = ReplyLog()
        let reviews = reviews()
        _ = await waitingReview(reviews, replies: first)

        #expect(await take(request("gh pr merge 1", replies: ReplyLog()), in: reviews))
    }

    @Test func unknownIdDecidesNothing() async {
        let replies = ReplyLog()
        let reviews = reviews()
        _ = await waitingReview(reviews, replies: replies)

        reviews.approve(UUID())

        #expect(replies.all.isEmpty)
    }

    @Test func approvingDropsTheDraft() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()

        reviews.approve(id)

        #expect(drafts.removed == [id])
    }

    @Test func unreadableDraftIsDropped() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        drafts.readFailure = .unreadable(path: "/d.json", reason: "JSON")

        reviews.submit(id)

        #expect(drafts.removed == [id])
    }

    @Test func writtenOverflowDropsTheDraft() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        drafts.drafts[id] = ReviewDraft(
            id: id,
            comments: (1...300).map {
                ReviewComment(
                    path: "f\($0)", side: .head, lines: 1...1, quote: [], text: String(repeating: "x", count: 1_000))
            })

        reviews.submit(id)

        #expect(drafts.removed == [id])
    }

    // MARK: - Mutation (review 2)

    @Test func submitSaysItDecided() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()

        #expect(reviews.submit(id))
    }

    @Test func secondCommandBeforeGitAnswersIsNotARetry() {
        let reviews = reviews()
        changes.set(.success(Self.changeSet()), for: "/repo")
        _ = reviews.takes(request(replies: ReplyLog()))

        _ = reviews.takes(request("gh pr merge 1", replies: ReplyLog()))

        #expect(!log.items.contains { if case .rescheduled = $0 { true } else { false } })
    }

    @Test func cancellingTwiceKeepsTheReviewOpen() async {
        let reviews = reviews()
        changes.set(.success(Self.changeSet()), for: "/repo")
        let first = request(replies: ReplyLog())
        await take(first, in: reviews)
        reviews.cancel(first.id)
        let retry = request(at: 30, replies: ReplyLog())
        await take(retry, in: reviews)

        reviews.cancel(retry.id)

        #expect(reviews.pending(in: pane)?.isExpired == true)
        #expect(drafts.removed.isEmpty)
    }

    // MARK: - Final review

    /// I1: a late outcome belongs to the Claude session that asked; another agent in the same pane never gets it.
    @Test func lateOutcomeWaitsForTheSessionThatAsked() async {
        let replies = ReplyLog()
        let reviews = reviews()
        var session = "s1"
        reviews.sessionOf = { _ in session }
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()
        reviews.expire(now: t0.addingTimeInterval(600))
        reviews.approve(id)
        session = "s2"

        reviews.agentWaiting(in: pane)
        let deliveredToOther = log.items.contains { if case .deliver = $0 { true } else { false } }
        session = "s1"
        reviews.agentWaiting(in: pane)

        #expect(!deliveredToOther)
        #expect(log.items.contains { if case .problem = $0 { true } else { false } })
        #expect(log.items.filter { if case .deliver = $0 { true } else { false } }.count == 1)
    }

    /// M3: what git could not do reaches the card in the interface's words.
    @Test func gitFailureIsWordedFromTheCatalog() async {
        let reviews = reviews()
        changes.set(.failure(.gitFailed(operation: "merge-base", reason: "exit 128")), for: "/repo")

        await take(request(replies: ReplyLog()), in: reviews)

        #expect(reviews.pending(in: pane)?.problem == "Git no pudo leer el cambio (merge-base: exit 128).")
    }

    // MARK: - Closing mutation

    @Test func holdsOnlyIntegrationCommandsWhenEnabled() {
        let use = { (command: String) in ToolUse(tool: "Bash", command: command, cwd: "/repo") }

        #expect(reviews(enabled: false).holds(use("git push")) == false)
        #expect(reviews().holds(use("git status")) == false)
        #expect(reviews().holds(use("git push")) == true)
    }

    @Test func submitWithoutCommentsDropsTheDraft() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()

        reviews.submit(id)

        #expect(drafts.removed == [id])
    }

    @Test func pastDeadlineBeforeGitAnswersAnswersNobody() {
        let replies = ReplyLog()
        let reviews = reviews()
        changes.set(.success(Self.changeSet()), for: "/repo")
        _ = reviews.takes(request(replies: replies))

        reviews.expire(now: t0.addingTimeInterval(10_000))

        #expect(replies.all.isEmpty)
    }

    private func lateApproval(askedBy session: String?, current: String?) async -> IntegrationReviews {
        let reviews = reviews()
        reviews.sessionOf = { _ in session }
        let id = await waitingReview(reviews, replies: ReplyLog())?.id ?? UUID()
        reviews.expire(now: t0.addingTimeInterval(600))
        reviews.approve(id)
        reviews.sessionOf = { _ in current }
        return reviews
    }

    private var deliveries: Int { log.items.filter { if case .deliver = $0 { true } else { false } }.count }
    private var problems: Int { log.items.filter { if case .problem = $0 { true } else { false } }.count }

    @Test func sameSessionGetsItWithoutAWarning() async {
        let reviews = await lateApproval(askedBy: "s1", current: "s1")

        reviews.agentWaiting(in: pane)

        #expect(deliveries == 1)
        #expect(problems == 0)
    }

    @Test func unknownAskingSessionGetsItOnceWithoutAWarning() async {
        let reviews = await lateApproval(askedBy: nil, current: "s2")

        reviews.agentWaiting(in: pane)
        reviews.agentWaiting(in: pane)

        #expect(deliveries == 1)
        #expect(problems == 0)
    }

    @Test func otherSessionIsWarnedOnce() async {
        let reviews = await lateApproval(askedBy: "s1", current: "s2")

        reviews.agentWaiting(in: pane)
        reviews.agentWaiting(in: pane)

        #expect(problems == 1)
        #expect(deliveries == 0)
    }

    // MARK: - Things going away

    /// Review 2 (M12): Claude cancelling the tool ends its wait, not the user's review: it stays open, its draft
    /// too, and its outcome reaches the agent once it waits.
    @Test func cancelledHookKeepsTheReviewOpen() async {
        let replies = ReplyLog()
        let reviews = reviews()
        changes.set(.success(Self.changeSet()), for: "/repo")
        let held = request(replies: replies)
        await take(held, in: reviews)
        let id = reviews.pending(in: pane)?.id ?? UUID()

        reviews.cancel(held.id)

        #expect(reviews.pending(in: pane)?.isExpired == true)
        #expect(drafts.removed.isEmpty)
        #expect(log.items.last.map { if case .expired = $0 { true } else { false } } == true)
        #expect(reviews.nextDeadline == nil)
        reviews.isAgentWaiting = { _ in true }
        reviews.approve(id)
        #expect(
            log.items.contains(
                .deliver(text: "Revisión aprobada en Smalti: puedes continuar con `git push`.", pane: pane)))
    }

    @Test func decidingSaysWhetherItDecided() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()

        #expect(reviews.submit(UUID()) == false)
        #expect(reviews.approve(id) == true)
        #expect(reviews.approve(id) == false)
    }

    @Test func closingTheAgentPaneDeniesAndDropsTheDraft() async {
        let replies = ReplyLog()
        let reviews = reviews()
        let id = await waitingReview(reviews, replies: replies)?.id ?? UUID()

        reviews.paneClosed(pane)

        #expect(replies.all.count == 1)
        #expect(reviews.allPending.isEmpty)
        #expect(drafts.removed == [id])
    }

    @Test func stoppingDeniesEverything() async {
        let replies = ReplyLog()
        let reviews = reviews()
        _ = await waitingReview(reviews, replies: replies)

        reviews.stop()

        #expect(replies.all.count == 1)
        #expect(reviews.allPending.isEmpty)
    }
}

/// Spec F10: the guard offers allowed calls to the review.
@MainActor
@Suite("Approvals hand allowed calls to the review")
struct ApprovalsFollowUpTests {
    final class Taker: AllowedToolUseFollowUp {
        var taken: [String] = []
        func takes(_ request: GuardRequest) -> Bool {
            taken.append(request.use.command ?? "")
            return true
        }
        func holds(_ use: ToolUse) -> Bool { use.command?.contains("git push") == true }
    }

    private func request(_ command: String, replies: ReplyLog) -> GuardRequest {
        GuardRequest(
            id: UUID(), pane: PaneID(), use: ToolUse(tool: "Bash", command: command, cwd: "/p"), environmentHosts: [],
            localVerdict: .allow, receivedAt: Date(), reply: { replies.record($0) })
    }

    @Test func allowedCallGoesToTheFollowUp() {
        let replies = ReplyLog()
        let taker = Taker()
        let approvals = AgentApprovals(home: "/Users/u", texts: .spanish)
        approvals.followUp = taker

        approvals.receive(request("git push", replies: replies))

        #expect(taker.taken == ["git push"])
        #expect(replies.all.isEmpty)
    }

    @Test func askingCallIsNotOffered() {
        let replies = ReplyLog()
        let taker = Taker()
        let approvals = AgentApprovals(home: "/Users/u", texts: .spanish)
        approvals.followUp = taker

        approvals.receive(request("terraform destroy && git push", replies: replies))

        #expect(taker.taken.isEmpty)
        #expect(approvals.allPending.count == 1)
    }

    @Test func approvedAskIsOfferedToTheFollowUp() {
        let replies = ReplyLog()
        let taker = Taker()
        let approvals = AgentApprovals(home: "/Users/u", texts: .spanish)
        approvals.followUp = taker
        approvals.receive(request("terraform destroy && git push", replies: replies))

        approvals.approve(approvals.allPending.first?.id ?? UUID())

        #expect(taker.taken == ["terraform destroy && git push"])
        #expect(replies.all.isEmpty)
    }

    @Test func rememberedAskIsOfferedToTheFollowUp() throws {
        let replies = ReplyLog()
        let taker = Taker()
        let approvals = AgentApprovals(home: "/Users/u", texts: .spanish)
        approvals.followUp = taker
        let remembered = RememberedApprovals(store: InMemoryApprovedCommands(), digest: FakeCommandDigest())
        let command = "terraform destroy && git push"
        guard
            case .ask(let subject) = ScreenToolUse.verdict(
                for: ToolUse(tool: "Bash", command: command, cwd: "/p"),
                context: GuardContext(settings: .standard, environmentHosts: [], texts: .spanish), home: "/Users/u")
        else {
            Issue.record("not asked")
            return
        }
        try remembered.remember(command, subject: subject, project: "/p")
        approvals.remembered = remembered

        approvals.receive(request(command, replies: replies))

        #expect(taker.taken == [command])
        #expect(replies.all.isEmpty)
    }

    @Test func heldCommandsAreNeverHandedOver() {
        let replies = ReplyLog()
        let taker = Taker()
        let approvals = AgentApprovals(home: "/Users/u", texts: .spanish)
        approvals.followUp = taker
        approvals.settings.delegateAfterSeconds = 30
        let held = GuardRequest(
            id: UUID(), pane: PaneID(), use: ToolUse(tool: "Bash", command: "terraform destroy && git push", cwd: "/p"),
            environmentHosts: [], localVerdict: .allow, receivedAt: Date(), acceptsQuestion: true,
            reply: { replies.record($0) })

        approvals.receive(held)

        #expect(approvals.allPending.count == 1)
        #expect(approvals.allPending.first?.delegateAt == nil)
    }

    /// Review 2 (I4): a key right after one decided an approval is not for the review the card now shows.
    @Test func keyRightAfterADecisionIsTooSoon() {
        let replies = ReplyLog()
        let approvals = AgentApprovals(home: "/Users/u", texts: .spanish)
        let held = request("terraform destroy", replies: replies)
        approvals.receive(held)
        let now = Date()

        _ = approvals.approveOldest(in: held.pane, now: now)

        #expect(approvals.decidedRecently(in: held.pane, now: now.addingTimeInterval(0.1)))
        #expect(!approvals.decidedRecently(in: held.pane, now: now.addingTimeInterval(1)))
    }

    @Test func noDecisionYetIsNotRecent() {
        let approvals = AgentApprovals(home: "/Users/u", texts: .spanish)

        #expect(!approvals.decidedRecently(in: PaneID(), now: Date()))
    }

    /// Final review I2: the key right after approving in the agent's pane lands with the focus on Neovim already.
    @Test func keyGateLooksAtTheReviewsPaneToo() {
        let replies = ReplyLog()
        let approvals = AgentApprovals(home: "/Users/u", texts: .spanish)
        let held = request("terraform destroy", replies: replies)
        approvals.receive(held)
        let now = Date()
        _ = approvals.approveOldest(in: held.pane, now: now)
        let review = PendingReview(
            id: UUID(), pane: held.pane, command: "git push", changeSet: nil, problem: nil, since: now,
            deadline: now.addingTimeInterval(600), isExpired: false)

        let editor = PaneID()

        #expect(!ReviewKeys(approvals: approvals).mayDecide(review, focused: editor, now: now.addingTimeInterval(0.1)))
        #expect(ReviewKeys(approvals: approvals).mayDecide(review, focused: editor, now: now.addingTimeInterval(1)))
    }

    /// Final review M7: a remembered approval held for a review does not say it was allowed by the rule.
    @Test func heldRememberedCommandDoesNotSayAllowed() throws {
        let replies = ReplyLog()
        let taker = Taker()
        let approvals = AgentApprovals(home: "/Users/u", texts: .spanish)
        approvals.followUp = taker
        var changes: [AgentApprovalChange] = []
        approvals.onChange = { changes.append($0) }
        let remembered = RememberedApprovals(store: InMemoryApprovedCommands(), digest: FakeCommandDigest())
        let command = "terraform destroy && git push"
        guard
            case .ask(let subject) = ScreenToolUse.verdict(
                for: ToolUse(tool: "Bash", command: command, cwd: "/p"),
                context: GuardContext(settings: .standard, environmentHosts: [], texts: .spanish), home: "/Users/u")
        else {
            Issue.record("not asked")
            return
        }
        try remembered.remember(command, subject: subject, project: "/p")
        approvals.remembered = remembered

        approvals.receive(request(command, replies: replies))

        #expect(!changes.contains { if case .allowedByRule = $0 { true } else { false } })
    }
}
