import Foundation
import SmaltiCore
import SmaltiCoreTestSupport
import Testing

/// Spec F7.5 A1, «Aprobar siempre en este proyecto»: the rule, the exact command and its environment, per project.
@MainActor
@Suite("Remembered approvals")
struct RememberedApprovalsTests {
    private let pane = PaneID()
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let rizaria = "/Users/u/dev/rizaria"

    private func request(
        _ command: String, cwd: String = "/Users/u/dev/rizaria/web", hosts: [String] = [], truncated: Bool = false,
        log: ReplyLog
    ) -> GuardRequest {
        let use = ToolUse(tool: "Bash", command: command, cwd: cwd)
        let verdict = ScreenToolUse.verdict(
            for: use, context: GuardContext(settings: .standard, environmentHosts: hosts, texts: .spanish),
            home: "/Users/u")
        return GuardRequest(
            id: UUID(), pane: pane, use: use, environmentHosts: hosts, localVerdict: verdict, receivedAt: t0,
            isTruncated: truncated, reply: { log.record($0) })
    }

    private func approvals(_ store: InMemoryApprovedCommands) -> AgentApprovals {
        let approvals = AgentApprovals(
            home: "/Users/u", texts: .spanish,
            projectRoot: { $0.hasPrefix("/Users/u/dev/rizaria") ? "/Users/u/dev/rizaria" : $0 })
        approvals.remembered = RememberedApprovals(store: store, digest: FakeCommandDigest())
        return approvals
    }

    /// Approves `command` with «aprobar siempre» and returns the store.
    private func remembering(_ command: String, cwd: String = "/Users/u/dev/rizaria/web") throws
        -> InMemoryApprovedCommands
    {
        let store = InMemoryApprovedCommands()
        let approvals = approvals(store)
        let log = ReplyLog()
        approvals.receive(request(command, cwd: cwd, log: log))
        let id = try #require(approvals.allPending.first?.id)
        #expect(try approvals.approveAlways(id))
        #expect(log.all == [.allow])
        return store
    }

    @Test func approveAlwaysStoresRuleEnvironmentDigestAndRedactedText() throws {
        let store = try remembering("pnpm db:push postgres://u:secreto@db.x.io/app")

        let entry = try #require(store.stored.first)
        #expect(entry.project == rizaria)
        #expect(entry.environment == .production)
        #expect(entry.digest == "d:pnpm db:push postgres://u:secreto@db.x.io/app")
        #expect(!entry.display.contains("secreto"))
        #expect(!entry.rule.isEmpty)
    }

    @Test func rememberedCommandIsAllowedWithoutACard() throws {
        let store = try remembering("terraform destroy")
        let approvals = approvals(store)
        let log = ReplyLog()
        var changes: [AgentApprovalChange] = []
        approvals.onChange = { changes.append($0) }

        approvals.receive(request("terraform destroy", log: log))

        #expect(log.all == [.allow])
        #expect(approvals.allPending.isEmpty)
        #expect(changes == [.allowedByRule(pane: pane, project: rizaria)])
    }

    @Test func anotherProjectAsksAgain() throws {
        let store = try remembering("terraform destroy")
        let approvals = approvals(store)

        approvals.receive(request("terraform destroy", cwd: "/Users/u/dev/solen", log: ReplyLog()))

        #expect(approvals.allPending.count == 1)
    }

    @Test func oneCharacterDifferentAsksAgain() throws {
        let store = try remembering("terraform destroy")
        let approvals = approvals(store)

        approvals.receive(request("terraform destroy ", log: ReplyLog()))

        #expect(approvals.allPending.count == 1)
    }

    /// Review focus 3: the same text against another environment is another approval.
    @Test func anotherEnvironmentAsksAgain() throws {
        let command = "node seed.js postgres://u@db.qa.example.com/x"
        let store = try remembering(command)
        let approvals = approvals(store)
        approvals.settings.productionHosts = []
        approvals.settings.nonProductionHosts = []
        let stored = try #require(store.stored.first)
        let moved = ApprovedCommand(
            project: stored.project, rule: stored.rule, environment: .nonProduction, digest: stored.digest,
            display: stored.display)
        try store.replace(with: [moved])

        approvals.receive(request(command, log: ReplyLog()))

        #expect(approvals.allPending.count == 1)
    }

    @Test func anotherRuleAsksAgain() throws {
        let store = try remembering("terraform destroy")
        let stored = try #require(store.stored.first)
        try store.replace(with: [
            ApprovedCommand(
                project: stored.project, rule: "otra regla", environment: stored.environment, digest: stored.digest,
                display: stored.display)
        ])
        let approvals = approvals(store)

        approvals.receive(request("terraform destroy", log: ReplyLog()))

        #expect(approvals.allPending.count == 1)
    }

    @Test func truncatedIsApprovedButNeverRemembered() throws {
        let store = InMemoryApprovedCommands()
        let approvals = approvals(store)
        let log = ReplyLog()
        approvals.receive(request("terraform destroy", truncated: true, log: log))
        let id = try #require(approvals.allPending.first?.id)

        #expect(try approvals.approveAlways(id))

        #expect(log.all == [.allow])
        #expect(store.stored.isEmpty)
    }

    @Test func secretsAreNeverRemembered() {
        let store = InMemoryApprovedCommands()
        let approvals = approvals(store)
        let log = ReplyLog()

        approvals.receive(request("cat .env", log: log))

        #expect(approvals.allPending.isEmpty)
        #expect(store.writes == 0)
        guard case .deny? = log.all.first else {
            Issue.record("a secret read was not denied: \(log.all)")
            return
        }
    }

    @Test func storeThatCannotBeWrittenKeepsTheCard() throws {
        let store = InMemoryApprovedCommands()
        let approvals = approvals(store)
        let log = ReplyLog()
        approvals.receive(request("terraform destroy", log: log))
        let id = try #require(approvals.allPending.first?.id)
        store.failure = .unwritable(path: "/s/approved-commands.json", reason: "disco lleno")

        #expect(throws: ApprovedCommandsError.unwritable(path: "/s/approved-commands.json", reason: "disco lleno")) {
            try approvals.approveAlways(id)
        }
        #expect(log.all.isEmpty)
        #expect(approvals.allPending.count == 1)
    }

    /// Review focus 4.
    @Test func unreadableStoreRemembersNothing() throws {
        let store = try remembering("terraform destroy")
        store.failure = .unreadable(path: "/s/approved-commands.json", reason: "JSON inválido")
        let approvals = approvals(store)

        approvals.receive(request("terraform destroy", log: ReplyLog()))

        #expect(approvals.allPending.count == 1)
    }

    @Test func forgetOneAsksAgain() throws {
        let store = try remembering("terraform destroy")
        let remembered = RememberedApprovals(store: store, digest: FakeCommandDigest())
        let entry = try #require(remembered.entries(in: rizaria).first)

        try remembered.forget(entry)

        #expect(remembered.entries(in: rizaria).isEmpty)
    }

    @Test func forgetAllLeavesOtherProjects() throws {
        let store = try remembering("terraform destroy")
        let other = try #require(
            try remembering("terraform destroy", cwd: "/Users/u/dev/solen").stored.first)
        try store.replace(with: store.stored + [other])
        let remembered = RememberedApprovals(store: store, digest: FakeCommandDigest())

        try remembered.forgetAll(in: rizaria)

        #expect(remembered.entries(in: rizaria).isEmpty)
        #expect(remembered.entries(in: "/Users/u/dev/solen").count == 1)
    }

    @Test func rememberingTwiceKeepsOneEntry() throws {
        let store = try remembering("terraform destroy")
        let approvals = approvals(store)
        approvals.remembered = RememberedApprovals(store: store, digest: FakeCommandDigest())
        let remembered = try #require(approvals.remembered)
        let subject = ApprovalSubject(
            command: "terraform destroy",
            findings: try #require(store.stored.first).rule.isEmpty
                ? [] : [GuardFinding(rule: try #require(store.stored.first).rule, environment: .undetermined)])

        try remembered.remember("terraform destroy", subject: subject, project: rizaria)

        #expect(store.stored.count == 1)
    }
}
