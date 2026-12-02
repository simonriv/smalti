import Foundation
import SmaltiCoreTestSupport
import Testing

@testable import SmaltiCore

/// Spec F11: what `smalti run` gets for its references, and what the audit keeps.
@MainActor
@Suite("Resolve secrets")
struct ResolveSecretsTests {
    private let key = FakeVaultKey()
    private let store = InMemoryVaultStore()
    private let audit = InMemoryVaultAudit()
    private let project = ProjectKey(path: "/r/app")
    private let now = Date(timeIntervalSince1970: 2_000_000)

    private func reference(_ text: String) -> SecretReference { SecretReference(parsing: text)! }

    private func subject(enabled: Bool = true) -> (ResolveSecrets, VaultSession) {
        let settings = VaultSettings(isEnabled: enabled, unlockMinutes: 10)
        let session = VaultSession(key: key, store: store, settings: settings, now: { [now] in now })
        return (ResolveSecrets(session: session, audit: audit, settings: { settings }, now: { [now] in now }), session)
    }

    private func request(_ references: [String: String], arguments: [String] = ["test"]) -> VaultRequest {
        VaultRequest(
            pane: nil, project: project, references: references.mapValues { reference($0) }, program: "npm",
            arguments: arguments, hasAgent: true)
    }

    private func seed(_ session: VaultSession, _ values: [String: String]) async throws {
        try await session.update(reason: "seed") { vault in
            for (text, value) in values { vault.set(Array(value.utf8), for: reference(text), in: project, at: now) }
        }
        session.close()
    }

    @Test func grantsTheValuesByVariable() async throws {
        let (resolve, session) = subject()
        try await seed(session, ["smalti://prod/DB": "postgres://u:pw@h/db"])

        let grant = try await resolve.resolve(request(["DATABASE_URL": "smalti://prod/DB"]), reason: "r").get()

        #expect(grant.values == ["DATABASE_URL": Array("postgres://u:pw@h/db".utf8)])
    }

    /// The audit names the pane as the panel shows it ("api · 1"), not by an id that means nothing after a restart.
    @Test func theAuditNamesThePaneByItsLabel() async throws {
        let (resolve, session) = subject()
        try await seed(session, ["smalti://default/A": "value-a"])
        var labelled = request(["A": "smalti://default/A"])
        labelled.paneLabel = "api · 1"

        let grant = try await resolve.resolve(labelled, reason: "r").get()
        resolve.finish(grant, end: VaultRunEnd(exitStatus: 0, signal: nil, replacements: 0))

        #expect(audit.all.last?.pane == "api · 1")
    }

    @Test func disabledRefusesWithoutTouchID() async {
        let (resolve, _) = subject(enabled: false)

        let result = await resolve.resolve(request(["A": "smalti://default/A"]), reason: "r")

        #expect(throws: VaultError.disabled) { try result.get() }
        #expect(key.unwrapCount == 0)
    }

    @Test func missingNamesEveryMissingReference() async throws {
        let (resolve, session) = subject()
        try await seed(session, ["smalti://default/A": "value-a"])

        let result = await resolve.resolve(
            request(["A": "smalti://default/A", "C": "smalti://default/C", "B": "smalti://prod/B"]), reason: "r")

        #expect(throws: VaultError.missing([reference("smalti://default/C"), reference("smalti://prod/B")])) {
            try result.get()
        }
    }

    @Test func emptyVaultIsMissingWithoutTouchID() async {
        let (resolve, _) = subject()

        let result = await resolve.resolve(request(["A": "smalti://default/A"]), reason: "r")

        #expect(throws: VaultError.missing([reference("smalti://default/A")])) { try result.get() }
        #expect(key.unwrapCount == 0)
    }

    @Test func useIsRecorded() async throws {
        let (resolve, session) = subject()
        try await seed(session, ["smalti://default/A": "value-a"])

        _ = await resolve.resolve(request(["A": "smalti://default/A"]), reason: "r")

        #expect(store.vault?.record(reference("smalti://default/A"), in: project)?.lastUsedAt == now)
    }

    @Test func finishedRunIsAuditedWithoutValues() async throws {
        let (resolve, session) = subject()
        try await seed(session, ["smalti://default/A": "value-aaaa"])
        let grant = try await resolve.resolve(
            request(["A": "smalti://default/A"], arguments: ["-u", "me:hunter22", "value-aaaa"]), reason: "r"
        ).get()

        resolve.finish(grant, end: VaultRunEnd(exitStatus: 3, signal: nil, replacements: 2))

        let entry = try #require(audit.all.last)
        #expect(entry.outcome == .granted)
        #expect(entry.references == ["smalti://default/A"])
        #expect(entry.hasAgent)
        #expect(entry.end == VaultRunEnd(exitStatus: 3, signal: nil, replacements: 2))
        #expect(!entry.arguments.contains("hunter22"))
        #expect(!String(describing: entry).contains("value-aaaa"))
    }

    @Test func refusalIsAuditedRightAway() async {
        let (resolve, _) = subject(enabled: false)

        _ = await resolve.resolve(request(["A": "smalti://default/A"]), reason: "r")

        #expect(audit.all.map(\.outcome) == [.denied("disabled")])
    }

    @Test func untrustedCallerIsAudited() {
        let (resolve, _) = subject()

        resolve.refuse(request(["A": "smalti://default/A"]), because: .untrustedCaller)

        #expect(audit.all.map(\.outcome) == [.denied("untrustedCaller")])
    }
}
