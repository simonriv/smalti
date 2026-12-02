import Foundation
import SmaltiCoreTestSupport
import Testing

@testable import SmaltiCore

/// Spec F11: the vault panel's actions.
@MainActor
@Suite("Manage secrets")
struct ManageSecretsTests {
    private let key = FakeVaultKey()
    private let store = InMemoryVaultStore()
    private let project = ProjectKey(path: "/r/app")
    private let reference = SecretReference(parsing: "smalti://default/API_KEY")!

    private func subject() -> (ManageSecrets, VaultSession) {
        let session = VaultSession(key: key, store: store, settings: .standard, now: { Date() })
        return (ManageSecrets(session: session, now: { Date(timeIntervalSince1970: 9) }), session)
    }

    @Test func setAndList() async throws {
        let (manage, _) = subject()

        try await manage.set("sk_live_abcdef", for: reference, in: project, reason: "r")

        let rows = try await manage.list(project, reason: "r")
        #expect(rows.map(\.reference) == [reference])
        #expect(rows.first?.isMaskable == true)
        #expect(rows.first?.changedAt == Date(timeIntervalSince1970: 9))
    }

    /// Mutation (review 1): rows come by environment, then name.
    @Test func listIsSortedByEnvironmentThenName() async throws {
        let (manage, _) = subject()
        for text in ["smalti://prod/B", "smalti://default/Z", "smalti://prod/A", "smalti://default/C"] {
            try await manage.set("value-123456", for: SecretReference(parsing: text)!, in: project, reason: "r")
        }

        let rows = try await manage.list(project, reason: "r").map(\.reference.text)

        #expect(rows == ["smalti://default/C", "smalti://default/Z", "smalti://prod/A", "smalti://prod/B"])
    }

    @Test func shortValueIsNotMaskable() async throws {
        let (manage, _) = subject()

        try await manage.set("12345", for: reference, in: project, reason: "r")

        #expect(try await manage.list(project, reason: "r").first?.isMaskable == false)
    }

    @Test func deleteRemoves() async throws {
        let (manage, _) = subject()
        try await manage.set("sk_live_abcdef", for: reference, in: project, reason: "r")

        try await manage.delete(reference, in: project, reason: "r")

        #expect(try await manage.list(project, reason: "r").isEmpty)
    }

    @Test func revealAsksForTouchIDEvenWhenOpen() async throws {
        let (manage, session) = subject()
        try await manage.set("sk_live_abcdef", for: reference, in: project, reason: "r")
        #expect(session.isOpen)

        let value = try await manage.reveal(reference, in: project, reason: "reveal")

        #expect(value == "sk_live_abcdef")
        #expect(key.reasons == ["reveal"])
    }

    @Test func revealOfAMissingSecretFails() async throws {
        let (manage, _) = subject()
        try await manage.set("sk_live_abcdef", for: reference, in: project, reason: "r")

        await #expect(throws: VaultError.missing([SecretReference(parsing: "smalti://default/OTHER")!])) {
            try await manage.reveal(SecretReference(parsing: "smalti://default/OTHER")!, in: project, reason: "r")
        }
    }

    @Test func reassignMovesWithoutDuplicates() async throws {
        let (manage, _) = subject()
        try await manage.set("sk_live_abcdef", for: reference, in: ProjectKey(path: "/old"), reason: "r")

        try await manage.reassign(ProjectKey(path: "/old"), to: project, reason: "r")

        #expect(try await manage.projects(reason: "r") == [project])
    }

    @Test func projectsAreSorted() async throws {
        let (manage, _) = subject()
        try await manage.set("sk_live_abcdef", for: reference, in: ProjectKey(path: "/z"), reason: "r")
        try await manage.set("sk_live_abcdef", for: reference, in: ProjectKey(path: "/a"), reason: "r")

        #expect(try await manage.projects(reason: "r").map(\.path) == ["/a", "/z"])
    }
}
