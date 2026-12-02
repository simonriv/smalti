import SmaltiCore

/// `[guards]` (spec F7.5): `production_hosts`, `non_production_hosts` and `provider_api_hosts`, lists of host
/// names where `*` stands for one or more labels, and (A1) `delegate_after_seconds`, an integer from 0 to 600. An
/// unwritten key keeps its default.
enum GuardsReader {
    static func read(_ section: TOMLSection) throws(ConfigError) -> GuardSettings {
        try section.rejectUnknownKeys(allowed: [
            "production_hosts", "non_production_hosts", "provider_api_hosts", "delegate_after_seconds",
        ])
        var settings = GuardSettings.standard
        settings.productionHosts = try section.texts("production_hosts") ?? settings.productionHosts
        settings.nonProductionHosts = try section.texts("non_production_hosts") ?? settings.nonProductionHosts
        settings.providerAPIHosts = try section.texts("provider_api_hosts") ?? settings.providerAPIHosts
        if let seconds = try section.integer("delegate_after_seconds", within: GuardSettings.delegateAfterRange) {
            settings.delegateAfterSeconds = seconds
        }
        return settings
    }
}
