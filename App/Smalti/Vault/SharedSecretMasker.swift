import os
import SmaltiCore

/// F11: the app's one masker, readable from any thread (the timeline's reads, the log export, the session save).
/// `VaultSession` replaces it on each read of the vault; it stays empty until the vault opens in this run of the app
/// and then lives until the app quits (spec F11).
final class SharedSecretMasker: Sendable {
    private let current = OSAllocatedUnfairLock(initialState: SecretMasker.empty)

    var masker: SecretMasker { current.withLock { $0 } }

    func replace(with masker: SecretMasker) {
        current.withLock { $0 = masker }
    }

    func masked(_ text: String) -> String { masker.masked(text) }
}
