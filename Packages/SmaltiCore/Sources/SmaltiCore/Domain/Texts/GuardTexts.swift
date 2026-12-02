/// F7.7: the guards' words (spec F7.5): rules, environments, the approval card and what the agent reads.
public struct GuardTexts: Sendable, Equatable {
    /// When no finding names the rule.
    public let command: String
    public let against: TextTemplate
    public let environments: [EnvironmentKind: String]
    public let causes: [EnvironmentCause: String]
    public let withKeyword: TextTemplate
    public let noVisibleSQL: TextTemplate
    public let databaseURL: String
    public let providerAPI: TextTemplate
    public let oversized: String
    public let nested: String
    public let counter: TextTemplate
    public let expires: TextTemplate
    public let footer: TextTemplate
    /// A1: the card's third action and the hand-over countdown.
    public let always: String
    public let alwaysAgainstProduction: String
    /// «⌥⇧⌘↩ aprobar siempre…» inside the footer, only when the command can be remembered.
    public let alwaysPart: TextTemplate
    public let handsOver: TextTemplate
    public let secretReason: TextTemplate
    public let rejectedReason: TextTemplate
    public let expiredReason: TextTemplate
    /// A1: what Claude's own prompt shows when Smalti hands the decision over.
    public let delegatedReason: TextTemplate
    public let unreachable: String
    public let outdatedIntegration: String
    public let cancelled: String
    public let unreadableInput: String
    public let paneClosed: String
    public let tooManyPending: String
    public let unreadableFile: TextTemplate
    public let unwritableFile: TextTemplate
    public let homeFolder: String
    public let notAnObject: String
    public let denyNotAList: String
    public let invalidJSON: String
    /// A1: why `approved-commands.json` is left alone.
    public let otherVersion: String

    public static let spanish = GuardTexts(
        command: "comando", against: "{rule} contra {environment}",
        environments: [.production: "PROD", .nonProduction: "QA/desarrollo", .local: "local"],
        causes: [
            .unrecognizedHost: "host no reconocido", .undetermined: "no determinado",
            .linkedProject: "proyecto enlazado",
        ],
        withKeyword: "{program} con {keyword}", noVisibleSQL: "{program} sin SQL visible",
        databaseURL: "URL de base de datos", providerAPI: "API de {provider} ({method})",
        oversized: "comando demasiado largo para revisarlo", nested: "comando anidado demasiado para revisarlo",
        counter: "1 de {count}", expires: "vence en {minutes} min",
        footer: "{approve} aprobar   {always}{reject} rechazar   {expires}",
        always: "aprobar siempre en este proyecto",
        alwaysAgainstProduction: "aprobar siempre en este proyecto (contra PROD)", alwaysPart: "{keys} {text}   ",
        handsOver: "pasa a Claude en {minutes} min",
        secretReason:
            "Smalti bloquea la lectura de archivos de secretos ({path}). No intentes leerlo por otra vía: pide al usuario el dato que necesites.",
        rejectedReason:
            "El usuario rechazó en Smalti este comando ({rule}, contra {environment}). No lo reintentes ni busques otra vía; pregunta qué hacer.",
        expiredReason: "Nadie aprobó el comando en Smalti en {minutes} minutos.",
        delegatedReason:
            "Smalti: {rule} contra {environment} en {project}. Nadie lo aprobó en el Mac; confírmalo aquí.",
        unreachable: "Smalti no respondió (app cerrada o socket caído): el comando queda bloqueado.",
        outdatedIntegration:
            "Este comando necesita la aprobación de Smalti y la integración instalada es antigua: actualízala desde ⌘K.",
        cancelled: "Claude canceló la herramienta antes de que el usuario decidiera.",
        unreadableInput: "Smalti no pudo leer la petición del hook: la herramienta queda bloqueada.",
        paneClosed: "El panel de Smalti se cerró antes de aprobar el comando.",
        tooManyPending: "Hay demasiados comandos esperando aprobación en Smalti.",
        unreadableFile: "No se pudo leer {path}: {reason}", unwritableFile: "No se pudo escribir {path}: {reason}",
        homeFolder: "es tu carpeta personal: Smalti no escribe tu configuración global",
        notAnObject: "no es un objeto JSON", denyNotAList: "permissions.deny no es una lista de textos",
        invalidJSON: "JSON inválido", otherVersion: "lo escribió otra versión de Smalti")

    public static let english = GuardTexts(
        command: "command", against: "{rule} against {environment}",
        environments: [.production: "PROD", .nonProduction: "QA/development", .local: "local"],
        causes: [
            .unrecognizedHost: "unrecognized host", .undetermined: "undetermined", .linkedProject: "linked project",
        ],
        withKeyword: "{program} with {keyword}", noVisibleSQL: "{program} without visible SQL",
        databaseURL: "database URL", providerAPI: "{provider} API ({method})",
        oversized: "command too long to review", nested: "command nested too deeply to review",
        counter: "1 of {count}", expires: "expires in {minutes} min",
        footer: "{approve} approve   {always}{reject} reject   {expires}",
        always: "always in this project", alwaysAgainstProduction: "always in this project (against PROD)",
        alwaysPart: "{keys} {text}   ",
        handsOver: "goes to Claude in {minutes} min",
        secretReason:
            "Smalti blocks reading secret files ({path}). Don’t try to read it another way: ask the user for the value you need.",
        rejectedReason:
            "The user rejected this command in Smalti ({rule}, against {environment}). Don’t retry it or look for another way; ask what to do.",
        expiredReason: "Nobody approved the command in Smalti within {minutes} minutes.",
        delegatedReason:
            "Smalti: {rule} against {environment} in {project}. Nobody approved it on the Mac; confirm it here.",
        unreachable: "Smalti didn’t answer (app closed or socket down): the command stays blocked.",
        outdatedIntegration:
            "This command needs Smalti’s approval and the installed integration is old: update it from ⌘K.",
        cancelled: "Claude cancelled the tool before the user decided.",
        unreadableInput: "Smalti couldn’t read the hook’s request: the tool stays blocked.",
        paneClosed: "The Smalti pane closed before the command was approved.",
        tooManyPending: "Too many commands are waiting for approval in Smalti.",
        unreadableFile: "Couldn’t read {path}: {reason}", unwritableFile: "Couldn’t write {path}: {reason}",
        homeFolder: "it’s your home folder: Smalti doesn’t write your global settings",
        notAnObject: "it isn’t a JSON object", denyNotAList: "permissions.deny isn’t a list of texts",
        invalidJSON: "invalid JSON", otherVersion: "another version of Smalti wrote it")
}
