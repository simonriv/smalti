import SmaltiCore
import Testing

/// Contract every `VaultKey` keeps (spec F11): a new data key unwraps to itself, and an altered or foreign wrapped
/// key is `tampered`, never a wrong key.
@MainActor
public enum VaultKeyContract {
    public static func roundTrips(_ key: some VaultKey) async throws {
        let (data, wrapped) = try key.newDataKey()

        #expect(data.count == 32)
        #expect(wrapped != data)
        #expect(try await key.unwrap(wrapped, reason: "contract") == data)
    }

    public static func freshKeysDiffer(_ key: some VaultKey) throws {
        #expect(try key.newDataKey().key != key.newDataKey().key)
    }

    public static func alteredIsTampered(_ key: some VaultKey) async throws {
        var (_, wrapped) = try key.newDataKey()
        wrapped[wrapped.count - 1] ^= 0x01

        await #expect(throws: VaultError.tampered) { try await key.unwrap(wrapped, reason: "contract") }
    }

    public static func foreignIsTampered(_ key: some VaultKey, other: some VaultKey) async throws {
        let (_, wrapped) = try other.newDataKey()

        await #expect(throws: VaultError.tampered) { try await key.unwrap(wrapped, reason: "contract") }
    }
}
