import Foundation
import SmaltiCore
import Testing

/// Spec F7.5 A1, the app's side in the domain: the «aprobar siempre» key and card, ⌘K, launch flags.
@Suite("Remote approval in the app")
struct RemoteApprovalAppTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func approval(
        _ command: String = "terraform destroy", environment: DetectedEnvironment = .undetermined,
        delegateAt: Date? = nil
    ) -> PendingApproval {
        PendingApproval(
            id: UUID(), pane: PaneID(),
            subject: ApprovalSubject(
                command: command, findings: [GuardFinding(rule: "terraform destroy", environment: environment)]),
            since: t0, deadline: t0.addingTimeInterval(600), delegateAt: delegateAt, project: "/Users/u/dev/rizaria")
    }

    private func card(_ approval: PendingApproval, texts: GuardTexts = .spanish) -> ApprovalCardContent {
        ApprovalCardContent(approval: approval, count: 1, workspace: "web", keys: .standard, now: t0, texts: texts)
    }

    private func commands(_ state: CatalogState) -> [Command] {
        CommandCatalog.commands(for: state, keymap: .standard, layouts: .standard, texts: .spanish)
    }

    private func state() throws -> CatalogState {
        let root = try WorkingDirectory(path: "/tmp/project")
        return CatalogState(
            workspaces: WorkspaceSet(
                first: Workspace.empty(name: "rizaria", rootDirectory: root, layout: DwindleLayout())
                    .adding(Pane(id: PaneID(), workingDirectory: root))))
    }

    // MARK: - Key

    @Test func approveAlwaysIsBoundWithCommand() throws {
        #expect(Keymap.standard.chord(for: .guardApproveAlways) == (try KeyChord.parse("cmd+shift+option+enter")))
        #expect(CommandID.allStandard.contains(.guardApproveAlways))
    }

    @Test func approveAlwaysIDNamesItsApproval() {
        let id = UUID()

        #expect(CommandID.guardApproveAlways(id: id).approval == .approveAlways(id))
    }

    // MARK: - Card

    @Test func cardOffersApprovingAlways() {
        #expect(card(approval()).alwaysText == "aprobar siempre en este proyecto (contra PROD)")
    }

    @Test func cardSaysProductionOnlyAgainstProduction() {
        let local = DetectedEnvironment(kind: .local, host: "localhost", cause: .localHost)

        #expect(card(approval(environment: local)).alwaysText == "aprobar siempre en este proyecto")
    }

    @Test func delegationCountdownReplacesExpiry() {
        let content = card(approval(delegateAt: t0.addingTimeInterval(120)))

        #expect(content.expiresText == "pasa a Claude en 2 min")
    }

    @Test func withoutDelegationTheCardStillExpires() {
        #expect(card(approval()).expiresText == "vence en 10 min")
    }

    @Test func footerInEnglish() {
        let content = card(approval(delegateAt: t0.addingTimeInterval(120)), texts: .english)

        #expect(
            content.footer
                == "⇧⌘↩ approve   ⌥⇧⌘↩ always in this project (against PROD)   ⇧⌘⎋ reject   goes to Claude in 2 min")
    }

    // MARK: - ⌘K

    @Test func paletteOffersAlwaysPerPendingRequest() throws {
        var state = try state()
        let pending = approval()
        state.pendingApprovals = [ApprovalEntry(approval: pending, workspace: "web")]

        let always = commands(state).filter { $0.id == .guardApproveAlways(id: pending.id) }

        #expect(always.map(\.title) == ["Aprobar siempre “terraform destroy” en rizaria"])
    }

    @Test func paletteOffersForgetOnlyWhenSomethingIsRemembered() throws {
        var state = try state()
        #expect(!commands(state).contains { $0.id == .guardForgetAll })

        let entry = ApprovedCommand(
            project: "/Users/u/dev/rizaria", rule: "terraform destroy", environment: .production, digest: "abc",
            display: "terraform destroy")
        state.rememberedApprovals = RememberedApprovalsState(project: "/Users/u/dev/rizaria", entries: [entry])
        let listed = commands(state)

        #expect(listed.first { $0.id == .guardForgetAll }?.title == "Olvidar aprobaciones de “rizaria”")
        #expect(
            listed.first { $0.id == .guardForget(entry) }?.title == "Olvidar “terraform destroy” en rizaria")
        #expect(CommandID.guardForget(entry).forgottenKey == entry.key)
    }

    // MARK: - Launch flags (UI tests)

    private func settings(_ arguments: [String: String]) -> LaunchSettings {
        LaunchSettings(
            arguments: arguments, home: URL(filePath: "/Users/u"), defaultStateDirectory: URL(filePath: "/tmp/s"))
    }

    @Test func delegateAfterArgumentOverridesTheConfig() {
        #expect(settings([LaunchSettings.delegateAfterKey: "2"]).delegateAfterSeconds == 2)
        #expect(settings([:]).delegateAfterSeconds == nil)
        #expect(settings([LaunchSettings.delegateAfterKey: "-1"]).delegateAfterSeconds == nil)
    }

    @Test func screenLockedArgumentStartsLocked() {
        #expect(settings([LaunchSettings.screenLockedKey: "YES"]).isScreenLockedAtLaunch)
        #expect(!settings([:]).isScreenLockedAtLaunch)
        #expect(LaunchSettings.guardArgumentKeys.contains(LaunchSettings.delegateAfterKey))
        #expect(LaunchSettings.guardArgumentKeys.contains(LaunchSettings.screenLockedKey))
    }

    // MARK: - Review 2 of A1

    @Test func cardHidesAlwaysForACutCommand() {
        let cut = PendingApproval(
            id: UUID(), pane: PaneID(), subject: approval().subject, since: t0, deadline: t0.addingTimeInterval(600),
            project: "/p", canBeRemembered: false)

        let content = card(cut)

        #expect(content.alwaysText == nil)
        #expect(content.footer == "⇧⌘↩ aprobar   ⇧⌘⎋ rechazar   vence en 10 min")
    }

    @Test func paletteHidesAlwaysForACutCommand() throws {
        var state = try state()
        let cut = PendingApproval(
            id: UUID(), pane: PaneID(), subject: approval().subject, since: t0, deadline: t0, project: "/p",
            canBeRemembered: false)
        state.pendingApprovals = [ApprovalEntry(approval: cut, workspace: "web")]

        #expect(!commands(state).contains { $0.id == .guardApproveAlways(id: cut.id) })
    }

    /// M3: the same command remembered against two environments gives two entries that forget one each.
    @Test func forgetIDsTellEnvironmentsApart() throws {
        var state = try state()
        let prod = ApprovedCommand(
            project: "/p", rule: "r", environment: .production, digest: "abc", display: "terraform destroy")
        let qa = ApprovedCommand(
            project: "/p", rule: "r", environment: .nonProduction, digest: "abc", display: "terraform destroy")
        state.rememberedApprovals = RememberedApprovalsState(project: "/p", entries: [prod, qa])

        let ids = commands(state).compactMap(\.id.forgottenKey)

        #expect(ids == [prod.key, qa.key])
        #expect(prod.key != qa.key)
    }

    /// Mutation (review 2): a «Olvidar…» entry is an action, never the current one.
    @Test func forgetEntriesAreNotCurrent() throws {
        var state = try state()
        let entry = ApprovedCommand(project: "/p", rule: "r", environment: .production, digest: "abc", display: "x")
        state.rememberedApprovals = RememberedApprovalsState(project: "/p", entries: [entry])

        let forget = commands(state).filter { $0.id.forgottenKey != nil || $0.id == .guardForgetAll }

        #expect(forget.count == 2)
        #expect(forget.allSatisfy { !$0.isCurrent })
    }
}
