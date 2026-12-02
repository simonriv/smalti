import Foundation
import SmaltiCore
import SmaltiCoreTestSupport
import Testing

@testable import SecureEnclaveVaultAdapter

/// Spec F11 (C8): the vault's key. The Secure Enclave key is only created and reloaded here (ephemeral, no
/// fingerprint); wrapping runs on the shared envelope with a software key.
@MainActor
@Suite("Vault keys")
struct VaultKeyTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "smalti-vk-\(UUID().uuidString)")

    private func software(allow: Bool = true) -> SoftwareVaultKey {
        SoftwareVaultKey(keyFile: folder.appending(path: "software.key")) { _ in allow }
    }

    @Test func softwareRoundTrips() async throws { try await VaultKeyContract.roundTrips(software()) }

    @Test func softwareFreshKeysDiffer() throws { try VaultKeyContract.freshKeysDiffer(software()) }

    @Test func softwareAlteredIsTampered() async throws { try await VaultKeyContract.alteredIsTampered(software()) }

    @Test func softwareForeignIsTampered() async throws {
        let other = SoftwareVaultKey(keyFile: folder.appending(path: "other.key")) { _ in true }

        try await VaultKeyContract.foreignIsTampered(software(), other: other)
    }

    @Test func softwareRefusedAuthorizationIsCancelled() async throws {
        let key = software(allow: false)
        let (_, wrapped) = try key.newDataKey()

        await #expect(throws: VaultError.cancelled) { try await key.unwrap(wrapped, reason: "r") }
    }

    @Test func softwareKeySurvivesARelaunch() async throws {
        let (data, wrapped) = try software().newDataKey()

        #expect(try await software().unwrap(wrapped, reason: "r") == data)
    }

    @Test func softwareKeyFileIsPrivate() throws {
        _ = try software().newDataKey()

        let mode =
            try FileManager.default.attributesOfItem(atPath: folder.appending(path: "software.key").path)[
                .posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func secureEnclaveKeyIsCreatedAndReloadedFromItsBlob() throws {
        try #require(SecureEnclaveVaultKey.isAvailable)

        let blob = try SecureEnclaveVaultKey.makeEphemeralBlob()

        #expect(try SecureEnclaveVaultKey.publicKey(ofBlob: blob).count == 65)
    }

    /// A blob that is not one is refused on load; an altered real blob only fails when used, which needs a
    /// fingerprint (deferred to the checklist).
    @Test func garbageSecureEnclaveBlobIsTampered() throws {
        try #require(SecureEnclaveVaultKey.isAvailable)
        let blob = Array(try SecureEnclaveVaultKey.makeEphemeralBlob().prefix(40))

        #expect(throws: VaultError.tampered) { try SecureEnclaveVaultKey.publicKey(ofBlob: blob) }
    }

    @Test func secureEnclaveWrapsWithoutTouchID() throws {
        try #require(SecureEnclaveVaultKey.isAvailable)
        let key = SecureEnclaveVaultKey(blobFile: folder.appending(path: "key.se"), ephemeral: true)

        let (data, wrapped) = try key.newDataKey()

        #expect(data.count == 32)
        #expect(wrapped.count > data.count)
    }
}
