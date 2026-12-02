import Foundation
import SmaltiCore
import Testing

@testable import SecureEnclaveVaultAdapter

/// Spec F11: the sealed vault on disk.
@MainActor
@Suite("Sealed vault file")
struct SealedVaultFileTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "smalti-sv-\(UUID().uuidString)/vault")
    private let key = (0..<32).map { UInt8($0) }
    private let wrapped: [UInt8] = [9, 9, 9]
    private let project = ProjectKey(path: "/r/app")
    private let secret = "postgres://u:VerySecret123@h/db"

    private func vault() -> Vault {
        var vault = Vault.empty
        vault.set(
            Array(secret.utf8), for: SecretReference(parsing: "smalti://prod/DB")!, in: project,
            at: Date(timeIntervalSince1970: 1))
        return vault
    }

    @Test func noVaultYet() throws {
        #expect(try SealedVaultFile(directory: folder).wrappedKey() == nil)
    }

    @Test func roundTrips() throws {
        let file = SealedVaultFile(directory: folder)

        try file.write(vault(), wrappedKey: wrapped, with: key)

        #expect(try file.wrappedKey() == wrapped)
        #expect(try file.read(with: key) == vault())
    }

    @Test func wrongKeyIsTampered() throws {
        let file = SealedVaultFile(directory: folder)
        try file.write(vault(), wrappedKey: wrapped, with: key)

        #expect(throws: VaultError.tampered) { try file.read(with: key.reversed()) }
    }

    @Test func noValueInTheBytesOnDisk() throws {
        try SealedVaultFile(directory: folder).write(vault(), wrappedKey: wrapped, with: key)

        let bytes = try Data(contentsOf: folder.appending(path: "vault.sealed"))
        #expect(bytes.range(of: Data("VerySecret123".utf8)) == nil)
        #expect(bytes.range(of: Data("DB".utf8)) == nil)
    }

    @Test func permissionsArePrivateAndNoTemporaryIsLeft() throws {
        try SealedVaultFile(directory: folder).write(vault(), wrappedKey: wrapped, with: key)

        let manager = FileManager.default
        #expect(try manager.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int == 0o700)
        let file = folder.appending(path: "vault.sealed").path
        #expect(try manager.attributesOfItem(atPath: file)[.posixPermissions] as? Int == 0o600)
        #expect(try manager.contentsOfDirectory(atPath: folder.path) == ["vault.sealed"])
    }

    @Test func corruptFileIsTampered() throws {
        let file = SealedVaultFile(directory: folder)
        try file.write(vault(), wrappedKey: wrapped, with: key)
        try Data("garbage".utf8).write(to: folder.appending(path: "vault.sealed"))

        #expect(throws: VaultError.self) { try file.read(with: key) }
    }
}
