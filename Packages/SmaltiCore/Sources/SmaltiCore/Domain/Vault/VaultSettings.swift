/// `[vault]` in `config.toml` (spec F11): whether `smalti run` resolves references and how long the vault stays
/// open after Touch ID (0 asks every time).
public struct VaultSettings: Equatable, Sendable {
    public let isEnabled: Bool
    public let unlockMinutes: Int

    public init(isEnabled: Bool, unlockMinutes: Int) {
        self.isEnabled = isEnabled
        self.unlockMinutes = unlockMinutes
    }

    public static let unlockMinutesRange = 0...60
    public static let standard = VaultSettings(isEnabled: true, unlockMinutes: 10)
}
