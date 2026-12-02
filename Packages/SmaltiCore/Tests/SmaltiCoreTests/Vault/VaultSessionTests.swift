import Foundation
import SmaltiCoreTestSupport
import Testing

@testable import SmaltiCore

/// Spec F11: when the vault asks for Touch ID and how long it stays open.
@MainActor
@Suite("Vault session")
struct VaultSessionTests {
    private let key = FakeVaultKey()
    private let store = InMemoryVaultStore()
    private let project = ProjectKey(path: "/r/app")
    private var now = Date(timeIntervalSince1970: 1_000_000)

    private func reference(_ text: String) -> SecretReference { SecretReference(parsing: text)! }

    private func session(minutes: Int = 10, clock: @escaping @MainActor () -> Date) -> VaultSession {
        VaultSession(
            key: key, store: store, settings: VaultSettings(isEnabled: true, unlockMinutes: minutes), now: clock)
    }

    private func seeded(_ subject: VaultSession) async throws {
        try await subject.update(reason: "seed") { vault in
            vault.set(Array("v1".utf8), for: reference("smalti://default/A"), in: project, at: now)
        }
    }

    /// Review 1 (I2): a first update that fails (a `smalti run` before any migration) must not keep a key that was
    /// never stored.
    @Test func aFailedFirstUpdateKeepsNoKey() async throws {
        let subject = session { Date() }
        _ = try? await subject.update(reason: "run") { _ throws(VaultError) in throw VaultError.missing([]) }

        try await seeded(subject)

        #expect(try await subject.read(reason: "r").record(reference("smalti://default/A"), in: project) != nil)
    }

    @Test func emptyVaultReadsWithoutTouchID() async throws {
        let subject = session { Date() }

        let vault = try await subject.read(reason: "r")

        #expect(vault == .empty)
        #expect(key.unwrapCount == 0)
    }

    @Test func firstWriteCreatesTheVaultWithoutTouchID() async throws {
        let subject = session { Date() }

        try await seeded(subject)

        #expect(key.unwrapCount == 0)
        #expect(store.writeCount == 1)
    }

    @Test func readingAnExistingVaultAsksOnceWithinTheWindow() async throws {
        var clock = now
        let subject = session { clock }
        try await seeded(subject)
        subject.close()

        _ = try await subject.read(reason: "first")
        clock += 9 * 60
        _ = try await subject.read(reason: "second")

        #expect(key.unwrapCount == 1)
        #expect(key.reasons == ["first"])
    }

    @Test func windowEndAsksAgain() async throws {
        var clock = now
        let subject = session { clock }
        try await seeded(subject)
        subject.close()

        _ = try await subject.read(reason: "r")
        clock += 10 * 60
        _ = try await subject.read(reason: "r")

        #expect(key.unwrapCount == 2)
    }

    @Test func zeroMinutesAsksEveryTime() async throws {
        let subject = session(minutes: 0) { Date() }
        try await seeded(subject)

        _ = try await subject.read(reason: "r")
        _ = try await subject.read(reason: "r")

        #expect(key.unwrapCount == 2)
        #expect(!subject.isOpen)
    }

    @Test func concurrentReadsShareOneTouchID() async throws {
        let subject = session { Date() }
        try await seeded(subject)
        subject.close()
        key.isHeld = true

        async let first = subject.read(reason: "one")
        async let second = subject.read(reason: "two")
        await Task.yield()
        await Task.yield()
        key.release()
        let both = try await [first, second]

        #expect(key.unwrapCount == 1)
        #expect(both[0] == both[1])
    }

    @Test func cancelledTouchIDFailsEveryWaiter() async throws {
        let subject = session { Date() }
        try await seeded(subject)
        subject.close()
        key.isHeld = true
        key.shouldCancel = true

        async let first = outcome { try await subject.read(reason: "one") }
        async let second = outcome { try await subject.read(reason: "two") }
        await Task.yield()
        await Task.yield()
        key.release()
        let results = await [first, second]

        for result in results {
            #expect(throws: VaultError.cancelled) { try result.get() }
        }
    }

    @Test func screenLockClosesAndRefuses() async throws {
        let subject = session { Date() }
        try await seeded(subject)
        _ = try await subject.read(reason: "r")

        subject.screenLocked(true)

        #expect(!subject.isOpen)
        await #expect(throws: VaultError.screenLocked) { try await subject.read(reason: "r") }
    }

    @Test func unlockingTheScreenAllowsTouchIDAgain() async throws {
        let subject = session { Date() }
        try await seeded(subject)
        subject.screenLocked(true)

        subject.screenLocked(false)

        #expect(try await subject.read(reason: "r").record(reference("smalti://default/A"), in: project) != nil)
    }

    @Test func closeForgetsTheKey() async throws {
        let subject = session { Date() }
        try await seeded(subject)
        _ = try await subject.read(reason: "r")

        subject.close()

        #expect(!subject.isOpen)
        _ = try await subject.read(reason: "r")
        #expect(key.unwrapCount == 1)
    }

    /// Mutation (review 1).
    @Test func closingForgetsTheExpiry() async throws {
        let subject = session { now }
        try await seeded(subject)

        subject.close()

        #expect(subject.expiresAt == nil)
    }

    @Test func newSettingsKeepAnOpenVaultOpen() async throws {
        let subject = session { now }
        try await seeded(subject)

        subject.update(VaultSettings(isEnabled: true, unlockMinutes: 20))

        #expect(subject.isOpen)
    }

    @Test func aCancelledTouchIDCanBeRetried() async throws {
        let subject = session { Date() }
        try await seeded(subject)
        subject.close()
        key.shouldCancel = true
        _ = try? await subject.read(reason: "r")
        key.shouldCancel = false

        _ = try await subject.read(reason: "r")

        #expect(key.unwrapCount == 2)
    }

    @Test func expiryIsReportedForTheAppTimer() async throws {
        let subject = session { now }
        try await seeded(subject)

        #expect(subject.expiresAt == now + 10 * 60)
    }

    @Test func failedWriteLeavesTheStoredVault() async throws {
        let subject = session { Date() }
        try await seeded(subject)
        store.failNextWrite = true

        await #expect(throws: VaultError.self) {
            try await subject.update(reason: "r") { $0.remove(reference("smalti://default/A"), in: project) }
        }

        #expect(store.vault?.record(reference("smalti://default/A"), in: project) != nil)
    }

    @Test func everyReadIsReported() async throws {
        var seen: [Vault] = []
        let subject = VaultSession(
            key: key, store: store, settings: .standard, now: { Date() }, didRead: { seen.append($0) })

        try await seeded(subject)

        #expect(seen.last?.record(reference("smalti://default/A"), in: project) != nil)
    }
}

private func outcome(_ body: () async throws -> Vault) async -> Result<Vault, any Error> {
    do { return .success(try await body()) } catch { return .failure(error) }
}
