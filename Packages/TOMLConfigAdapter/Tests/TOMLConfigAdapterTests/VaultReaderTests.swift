import SmaltiCore
import Testing

@testable import TOMLConfigAdapter

/// Spec F11: `[vault]` in `config.toml`.
@Suite("Vault settings in the TOML")
struct VaultReaderTests {
    private func parse(_ text: String) throws(ConfigError) -> SmaltiConfig {
        try TOMLConfigParser.parse(text, file: "config.toml")
    }

    @Test func defaultsWhenAbsent() throws {
        #expect(try parse("").vault == .standard)
    }

    @Test func vaultTableReads() throws {
        let vault = try parse("[vault]\nenabled = false\nunlock_minutes = 0\n").vault

        #expect(vault == VaultSettings(isEnabled: false, unlockMinutes: 0))
    }

    @Test func missingKeysKeepTheirDefault() throws {
        #expect(try parse("[vault]\nunlock_minutes = 60\n").vault == VaultSettings(isEnabled: true, unlockMinutes: 60))
    }

    @Test(arguments: ["-1", "61", "2.5"]) func minutesOutOfRangeNamesTheKey(_ value: String) {
        do {
            _ = try parse("[vault]\nunlock_minutes = \(value)\n")
            Issue.record("\(value) was accepted")
        } catch {
            #expect(error.key == "unlock_minutes")
            #expect(error.line == 2)
        }
    }

    @Test func unknownKeyRejected() {
        do {
            _ = try parse("[vault]\nminutes = 3\n")
            Issue.record("an unknown key was accepted")
        } catch {
            #expect(error.key == "minutes")
        }
    }
}
