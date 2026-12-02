import Testing

@testable import SmaltiCore

/// Spec F11: `[vault]` in `config.toml`.
@Suite("Vault settings")
struct VaultSettingsTests {
    @Test func standardIsEnabledWithTenMinutes() {
        #expect(VaultSettings.standard == VaultSettings(isEnabled: true, unlockMinutes: 10))
    }

    @Test(arguments: [0, 60]) func boundsAreValid(_ minutes: Int) {
        #expect(VaultSettings.unlockMinutesRange.contains(minutes))
    }

    @Test(arguments: [-1, 61]) func outsideBoundsAreInvalid(_ minutes: Int) {
        #expect(!VaultSettings.unlockMinutesRange.contains(minutes))
    }
}
