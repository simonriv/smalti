import SmaltiCore

/// `[input]`: `enabled`, `predictions`, `completions`, `highlighting` (booleans), `history_limit` and `generator_timeout_ms`
/// (integers within `InputSettings`' ranges). Unwritten keys keep their defaults.
enum InputReader {
    private static let flags = ["enabled", "predictions", "completions", "highlighting"]
    private static let historyLimitKey = "history_limit"
    private static let timeoutKey = "generator_timeout_ms"

    static func read(_ section: TOMLSection) throws(ConfigError) -> InputSettings {
        try section.rejectUnknownKeys(allowed: Set(flags + [historyLimitKey, timeoutKey]))
        var settings = InputSettings.standard
        settings.isEnabled = try section.flag("enabled") ?? settings.isEnabled
        settings.hasPredictions = try section.flag("predictions") ?? settings.hasPredictions
        settings.hasCompletions = try section.flag("completions") ?? settings.hasCompletions
        settings.isHighlighting = try section.flag("highlighting") ?? settings.isHighlighting
        if let limit = try section.integer(historyLimitKey, within: InputSettings.historyLimitRange) {
            settings.historyLimit = limit
        }
        if let timeout = try section.integer(timeoutKey, within: InputSettings.generatorTimeoutRange) {
            settings.generatorTimeout = .milliseconds(timeout)
        }
        return settings
    }
}
