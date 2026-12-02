import Foundation
import SmaltiCore
import Testing

/// Spec F7.5 A1: an approval nobody decides in Smalti goes to Claude's own permission prompt, after
/// `delegate_after_seconds` or at once while the screen is locked; `0` keeps the 10-minute denial.
@MainActor
@Suite("Approval delegation")
struct ApprovalDelegationTests {
    private let pane = PaneID()
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    final class ChangeLog {
        var items: [AgentApprovalChange] = []
    }

    private func request(
        _ command: String, at seconds: Double = 0, canAsk: Bool = true, truncated: Bool = false, log: ReplyLog
    ) -> GuardRequest {
        request(
            ToolUse(tool: "Bash", command: command, cwd: "/Users/u/dev/rizaria/web"), at: seconds, canAsk: canAsk,
            truncated: truncated, log: log)
    }

    private func request(
        _ use: ToolUse, at seconds: Double = 0, canAsk: Bool = true, truncated: Bool = false, log: ReplyLog
    ) -> GuardRequest {
        let verdict = ScreenToolUse.verdict(
            for: use, context: GuardContext(settings: .standard, environmentHosts: [], texts: .spanish),
            home: "/Users/u")
        return GuardRequest(
            id: UUID(), pane: pane, use: use, environmentHosts: [], localVerdict: verdict,
            receivedAt: t0.addingTimeInterval(seconds), isTruncated: truncated, acceptsQuestion: canAsk,
            reply: { log.record($0) })
    }

    private func approvals(
        delegateAfter: Int = 120, texts: GuardTexts = .spanish, changes: ChangeLog = ChangeLog()
    ) -> AgentApprovals {
        let approvals = AgentApprovals(
            home: "/Users/u", texts: texts, projectRoot: { _ in "/Users/u/dev/rizaria" })
        approvals.settings.delegateAfterSeconds = delegateAfter
        approvals.onChange = { changes.items.append($0) }
        return approvals
    }

    private let terraformReason =
        "Smalti: terraform destroy contra PROD en rizaria. Nadie lo aprobó en el Mac; confírmalo aquí."

    @Test func unansweredRequestIsDelegatedAfterTheDelay() {
        let log = ReplyLog()
        let approvals = approvals()
        approvals.receive(request("terraform destroy", log: log))

        approvals.expire(now: t0.addingTimeInterval(119))
        #expect(log.all.isEmpty)

        approvals.expire(now: t0.addingTimeInterval(120))
        #expect(log.all == [.delegate(terraformReason)])
        #expect(approvals.allPending.isEmpty)
    }

    @Test func delegationIsReportedWithWhatIsLeft() {
        let changes = ChangeLog()
        let approvals = approvals(changes: changes)
        approvals.receive(request("terraform destroy", log: ReplyLog()))
        approvals.receive(request("terraform destroy", at: 60, log: ReplyLog()))

        approvals.expire(now: t0.addingTimeInterval(120))

        guard case .delegated(_, let remaining)? = changes.items.last else {
            Issue.record("no delegation reported: \(changes.items)")
            return
        }
        #expect(remaining == 1)
    }

    @Test func delegationOffKeepsTheTenMinuteDenial() {
        let log = ReplyLog()
        let approvals = approvals(delegateAfter: 0)
        approvals.receive(request("terraform destroy", log: log))

        approvals.expire(now: t0.addingTimeInterval(599))
        #expect(log.all.isEmpty)
        approvals.expire(now: t0.addingTimeInterval(600))
        #expect(log.all == [.deny(GuardReasons.expired(minutes: 10, texts: .spanish))])
    }

    @Test func lockingTheScreenDelegatesEveryPendingRequest() {
        let first = ReplyLog()
        let second = ReplyLog()
        let approvals = approvals()
        approvals.receive(request("terraform destroy", log: first))
        approvals.receive(request("terraform destroy", log: second))

        approvals.screenLocked(true)

        #expect(first.all == [.delegate(terraformReason)])
        #expect(second.all == [.delegate(terraformReason)])
    }

    @Test func requestArrivingWhileLockedIsDelegatedAtOnce() {
        let log = ReplyLog()
        let approvals = approvals()
        approvals.screenLocked(true)

        approvals.receive(request("terraform destroy", log: log))

        #expect(log.all == [.delegate(terraformReason)])
        #expect(approvals.allPending.isEmpty)
    }

    /// Review 1 note: a request handed over at once never shows a card nor notifies about one.
    @Test func requestDelegatedAtOnceIsNeverShownAsWaiting() {
        let changes = ChangeLog()
        let approvals = approvals(changes: changes)
        approvals.screenLocked(true)

        approvals.receive(request("terraform destroy", log: ReplyLog()))

        #expect(!changes.items.contains { if case .waiting = $0 { true } else { false } })
        #expect(changes.items.contains { if case .delegated = $0 { true } else { false } })
    }

    @Test func unlockingKeepsTheCardForNewRequests() {
        let log = ReplyLog()
        let approvals = approvals()
        approvals.screenLocked(true)
        approvals.screenLocked(false)

        approvals.receive(request("terraform destroy", log: log))

        #expect(log.all.isEmpty)
        #expect(approvals.allPending.count == 1)
    }

    /// Review focus 2.
    @Test func lockedScreenWithDelegationOffDelegatesNothing() {
        let log = ReplyLog()
        let approvals = approvals(delegateAfter: 0)
        approvals.receive(request("terraform destroy", log: log))

        approvals.screenLocked(true)
        approvals.receive(request("terraform destroy", log: log))

        #expect(log.all.isEmpty)
        #expect(approvals.allPending.count == 2)
    }

    /// Review focus 1: the first decision wins and the request is answered once.
    @Test func approvingAfterDelegationDoesNothing() throws {
        let log = ReplyLog()
        let approvals = approvals()
        approvals.receive(request("terraform destroy", log: log))
        let id = try #require(approvals.allPending.first?.id)
        approvals.expire(now: t0.addingTimeInterval(120))

        #expect(approvals.approve(id) == false)
        #expect(log.all.count == 1)
    }

    @Test func nextDeadlineIsTheDelegation() {
        let approvals = approvals()
        approvals.receive(request("terraform destroy", log: ReplyLog()))

        #expect(approvals.nextDeadline == t0.addingTimeInterval(120))
        #expect(approvals.allPending.first?.delegateAt == t0.addingTimeInterval(120))
    }

    @Test func delegationPastTheExpiryIsNeverScheduled() {
        let approvals = AgentApprovals(home: "/Users/u", timeout: 3, texts: .spanish)
        approvals.receive(request("terraform destroy", log: ReplyLog()))

        #expect(approvals.allPending.first?.delegateAt == nil)
        #expect(approvals.nextDeadline == t0.addingTimeInterval(3))
    }

    @Test func pendingKnowsItsProject() {
        let approvals = approvals()
        approvals.receive(request("terraform destroy", log: ReplyLog()))

        #expect(approvals.allPending.first?.project == "/Users/u/dev/rizaria")
    }

    // MARK: - Review 1 of A1

    /// I1: a CLI from before A1 cannot read `ask`; its requests keep the 10-minute denial.
    @Test func aCLIThatCannotAskIsNeverDelegated() {
        let log = ReplyLog()
        let approvals = approvals()
        approvals.receive(request("terraform destroy", canAsk: false, log: log))

        approvals.screenLocked(true)
        approvals.expire(now: t0.addingTimeInterval(599))
        #expect(log.all.isEmpty)
        #expect(approvals.allPending.first?.delegateAt == nil)

        approvals.expire(now: t0.addingTimeInterval(600))
        #expect(log.all == [.deny(GuardReasons.expired(minutes: 10, texts: .spanish))])
    }

    /// M4: a delay equal to the expiry never fires, but locking the screen still hands the request over.
    @Test func delayAtTheExpiryStillDelegatesOnLock() {
        let log = ReplyLog()
        let approvals = approvals(delegateAfter: 600)
        approvals.receive(request("terraform destroy", log: log))
        #expect(approvals.allPending.first?.delegateAt == nil)

        approvals.screenLocked(true)

        #expect(log.all == [.delegate(terraformReason)])
    }

    @Test func delayJustUnderTheExpiryIsScheduled() {
        let approvals = approvals(delegateAfter: 599)
        approvals.receive(request("terraform destroy", log: ReplyLog()))

        #expect(approvals.allPending.first?.delegateAt == t0.addingTimeInterval(599))
    }

    /// M5: turning delegation off while requests wait stops their hand-over.
    @Test func turningDelegationOffStopsPendingHandOver() {
        let log = ReplyLog()
        let approvals = approvals()
        approvals.receive(request("terraform destroy", log: log))

        approvals.settings.delegateAfterSeconds = 0
        approvals.expire(now: t0.addingTimeInterval(120))
        approvals.screenLocked(true)

        #expect(log.all.isEmpty)
        #expect(approvals.nextDeadline == t0.addingTimeInterval(600))
    }

    /// M5: a request queued while delegation was off is handed over on lock once it is on again.
    @Test func lockDelegatesWithTheCurrentSetting() {
        let log = ReplyLog()
        let approvals = approvals(delegateAfter: 0)
        approvals.receive(request("terraform destroy", log: log))

        approvals.settings.delegateAfterSeconds = 120
        approvals.screenLocked(true)

        #expect(log.all == [.delegate(terraformReason)])
    }

    /// M6: past both moments (the Mac slept), the expiry wins: nobody saw it in time.
    @Test func bothElapsedDenies() {
        let log = ReplyLog()
        let approvals = approvals()
        approvals.receive(request("terraform destroy", log: log))

        approvals.expire(now: t0.addingTimeInterval(700))

        #expect(log.all == [.deny(GuardReasons.expired(minutes: 10, texts: .spanish))])
    }

    /// M7 (A1-C5): a secret read is denied at once, never queued or handed over.
    @Test func secretIsNeverDelegated() {
        let log = ReplyLog()
        let changes = ChangeLog()
        let approvals = approvals(changes: changes)
        approvals.screenLocked(true)

        approvals.receive(request(ToolUse(tool: "Read", filePath: "/Users/u/.ssh/id_rsa", cwd: "/p"), log: log))

        #expect(log.all.count == 1)
        guard case .deny? = log.all.first else {
            Issue.record("a secret read was not denied: \(log.all)")
            return
        }
        #expect(!changes.items.contains { if case .delegated = $0 { true } else { false } })
    }

    @Test func delegatedReasonInEnglish() {
        let log = ReplyLog()
        let approvals = approvals(texts: .english)
        approvals.receive(request("terraform destroy", log: log))

        approvals.screenLocked(true)

        #expect(
            log.all == [
                .delegate(
                    "Smalti: terraform destroy against PROD in rizaria. Nobody approved it on the Mac; confirm it here."
                )
            ])
    }

    // MARK: - Review 2 of A1

    /// I2: a hand-over changes the card, so a key pressed right after it is not taken for the next command.
    @Test func keyRightAfterAHandOverIsIgnored() throws {
        let approvals = approvals()
        approvals.receive(request("terraform destroy", log: ReplyLog()))
        approvals.receive(request("terraform apply", at: 60, log: ReplyLog()))

        approvals.expire(now: t0.addingTimeInterval(120))

        #expect(approvals.approveOldest(in: pane, now: t0.addingTimeInterval(120.1)) == .tooSoon)
        #expect(try approvals.approveAlwaysOldest(in: pane, now: t0.addingTimeInterval(120.1)) == .tooSoon)
        #expect(approvals.approveOldest(in: pane, now: t0.addingTimeInterval(121)) == .decided)
    }

    /// M2: a command the CLI cut cannot be remembered, so the card does not offer it.
    @Test func truncatedCannotBeRemembered() {
        let approvals = approvals()
        approvals.receive(request("terraform destroy", truncated: true, log: ReplyLog()))
        approvals.receive(request("terraform destroy", log: ReplyLog()))

        #expect(approvals.allPending.map(\.canBeRemembered) == [false, true])
    }

    /// M7: one name for a project, whatever its trailing slash.
    @Test func projectNameIsTheLastFolder() {
        #expect(ProjectNames.name(of: "/Users/u/dev/rizaria") == "rizaria")
        #expect(ProjectNames.name(of: "/Users/u/dev/rizaria/") == "rizaria")
        #expect(ProjectNames.name(of: "/") == "/")
    }

    // MARK: - Final review of A1

    /// M5: a command the guard could not read whole is never handed over; it waits for the card.
    @Test func commandTooNestedToJudgeIsNotHandedOver() {
        let log = ReplyLog()
        let approvals = approvals()
        var nested = "ls"
        for _ in 0..<6 { nested = "bash -c '\(nested.replacing("'", with: #"'\''"#))'" }
        approvals.receive(request(nested, log: log))
        #expect(approvals.allPending.first?.delegateAt == nil)

        approvals.screenLocked(true)
        approvals.expire(now: t0.addingTimeInterval(300))

        #expect(log.all.isEmpty)
        #expect(approvals.allPending.count == 1)
    }

    @Test func truncatedCommandIsNotHandedOver() {
        let log = ReplyLog()
        let approvals = approvals()
        approvals.receive(request("terraform destroy", truncated: true, log: log))

        approvals.screenLocked(true)

        #expect(log.all.isEmpty)
    }
}
