import SmaltiCore

/// `[vault]` (spec F11): `enabled` and `unlock_minutes` (0…60). An unwritten key keeps its default.
enum VaultReader {
    static func read(_ section: TOMLSection) throws(ConfigError) -> VaultSettings {
        try section.rejectUnknownKeys(allowed: ["enabled", "unlock_minutes"])
        let standard = VaultSettings.standard
        return VaultSettings(
            isEnabled: try section.flag("enabled") ?? standard.isEnabled,
            unlockMinutes: try section.integer("unlock_minutes", within: VaultSettings.unlockMinutesRange)
                ?? standard.unlockMinutes)
    }
}
