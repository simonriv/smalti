import Foundation
import SmaltiCoreTestSupport
import Testing

@testable import SmaltiCore

/// Spec F11 (C12): the recovery copy.
@MainActor
@Suite("Recovery copy")
struct RecoveryCopyTests {
    private let project = ProjectKey(path: "/r/app")
    private let reference = SecretReference(parsing: "smalti://default/A")!
    private let passphrase = "correct horse battery"

    private func vault(with value: String, at seconds: TimeInterval) async throws -> (VaultSession, InMemoryVaultStore)
    {
        let store = InMemoryVaultStore()
        let session = VaultSession(key: FakeVaultKey(), store: store, settings: .standard, now: { Date() })
        let reference = self.reference
        let project = self.project
        try await session.update(reason: "seed") {
            $0.set(Array(value.utf8), for: reference, in: project, at: Date(timeIntervalSince1970: seconds))
        }
        return (session, store)
    }

    @Test func exportThenImportElsewhereGivesTheSameVault() async throws {
        let (source, sourceStore) = try await vault(with: "value-1", at: 1)
        let copy = try await RecoveryCopy(session: source, cipher: FakeRecoveryCipher()).export(
            passphrase: passphrase, reason: "r")
        let targetStore = InMemoryVaultStore()
        let target = VaultSession(key: FakeVaultKey(), store: targetStore, settings: .standard, now: { Date() })

        let count = try await RecoveryCopy(session: target, cipher: FakeRecoveryCipher()).restore(
            copy, passphrase: passphrase, reason: "r")

        #expect(count == 1)
        #expect(targetStore.vault == sourceStore.vault)
    }

    @Test func wrongPassphraseTouchesNothing() async throws {
        let (source, _) = try await vault(with: "value-1", at: 1)
        let copy = try await RecoveryCopy(session: source, cipher: FakeRecoveryCipher()).export(
            passphrase: passphrase, reason: "r")
        let targetStore = InMemoryVaultStore()
        let target = VaultSession(key: FakeVaultKey(), store: targetStore, settings: .standard, now: { Date() })

        await #expect(throws: VaultError.wrongPassphrase) {
            try await RecoveryCopy(session: target, cipher: FakeRecoveryCipher()).restore(
                copy, passphrase: "wrong passphrase!", reason: "r")
        }

        #expect(targetStore.vault == nil)
    }

    @Test func newerValueWinsWhenMerging() async throws {
        let (older, _) = try await vault(with: "old-value", at: 1)
        let (newer, newerStore) = try await vault(with: "new-value", at: 2)
        let copy = try await RecoveryCopy(session: older, cipher: FakeRecoveryCipher()).export(
            passphrase: passphrase, reason: "r")

        _ = try await RecoveryCopy(session: newer, cipher: FakeRecoveryCipher()).restore(
            copy, passphrase: passphrase, reason: "r")

        #expect(newerStore.vault?.record(reference, in: project)?.value == Array("new-value".utf8))
    }

    @Test func shortPassphraseIsRefused() async throws {
        let (source, _) = try await vault(with: "value-1", at: 1)

        await #expect(throws: VaultError.weakPassphrase) {
            try await RecoveryCopy(session: source, cipher: FakeRecoveryCipher()).export(
                passphrase: "short", reason: "r")
        }
    }
}
