import SmaltiCore

/// `[review]` (spec F10): `enabled`, `base_branches` and `commands`. An unwritten key keeps its default.
enum ReviewReader {
    static func read(_ section: TOMLSection) throws(ConfigError) -> ReviewSettings {
        try section.rejectUnknownKeys(allowed: ["enabled", "base_branches", "commands"])
        let standard = ReviewSettings.standard
        return ReviewSettings(
            isEnabled: try section.flag("enabled") ?? standard.isEnabled,
            baseBranches: try section.texts("base_branches") ?? standard.baseBranches,
            commands: try section.texts("commands") ?? standard.commands)
    }
}
