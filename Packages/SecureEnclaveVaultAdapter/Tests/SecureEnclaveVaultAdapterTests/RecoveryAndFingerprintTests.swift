import Foundation
import SmaltiCore
import Testing

@testable import SecureEnclaveVaultAdapter

/// Spec F11 (C12): the recovery copy's cipher, and the masker's fingerprints.
@Suite("Recovery cipher and fingerprints")
struct RecoveryAndFingerprintTests {
    private let vault: Vault = {
        var vault = Vault.empty
        vault.set(
            Array("tok_live_123456".utf8), for: SecretReference(parsing: "smalti://default/T")!,
            in: ProjectKey(path: "/r"), at: Date(timeIntervalSince1970: 1))
        return vault
    }()

    @Test func passphraseRoundTripsAndHidesTheValue() throws {
        let cipher = PassphraseRecovery()

        let sealed = try cipher.seal(vault, passphrase: "correct horse battery")

        #expect(!Data(sealed).contains(Data("tok_live_123456".utf8)))
        #expect(try cipher.open(sealed, passphrase: "correct horse battery") == vault)
    }

    @Test func wrongPassphrase() throws {
        let sealed = try PassphraseRecovery().seal(vault, passphrase: "correct horse battery")

        #expect(throws: VaultError.wrongPassphrase) {
            try PassphraseRecovery().open(sealed, passphrase: "incorrect horse battery")
        }
    }

    @Test func usesTheSpecIterations() {
        #expect(PassphraseRecovery.iterations == 600_000)
    }

    @Test func notARecoveryFile() {
        #expect(throws: VaultError.tampered) {
            try PassphraseRecovery().open(Array("hello".utf8), passphrase: "correct horse battery")
        }
    }

    @Test func fingerprintsAreKeyedPerInstance() {
        let bytes = Array("secret-value".utf8)[...]

        #expect(HMACFingerprints().fingerprint(bytes) != HMACFingerprints().fingerprint(bytes))
    }

    @Test func fingerprintsAreStableWithinAnInstance() {
        let fingerprints = HMACFingerprints()

        #expect(fingerprints.fingerprint(Array("abc".utf8)[...]) == fingerprints.fingerprint(Array("abc".utf8)[...]))
        #expect(fingerprints.fingerprint(Array("abc".utf8)[...]).count == 32)
    }
}

extension Data {
    fileprivate func contains(_ other: Data) -> Bool { range(of: other) != nil }
}
