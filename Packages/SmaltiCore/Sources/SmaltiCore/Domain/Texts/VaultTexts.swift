/// F11: the vault's words that the domain and the CLI say: Touch ID's reasons, `smalti run`'s errors and the
/// migration's warnings. The panel's own labels live in the app's catalog.
public struct VaultTexts: Sendable, Equatable {
    /// Touch ID: a process asks for secrets; the panel opens; one value is revealed; a migration; a recovery copy.
    public let reasonRun: PluralText
    public let reasonPanel: String
    public let reasonReveal: TextTemplate
    public let reasonMigrate: PluralText
    public let reasonExport: String
    public let reasonImport: String
    /// `smalti run`'s messages on stderr.
    public let runMissing: TextTemplate
    public let runConflict: TextTemplate
    public let runUnavailable: String
    public let runCancelled: String
    public let runScreenLocked: String
    public let runUntrusted: String
    public let runDisabled: TextTemplate
    public let runFailed: TextTemplate
    public let runNotFound: TextTemplate
    public let runUsage: String
    /// The migration's confirmation and outcome.
    public let gitHistoryWarning: String
    public let tooShortWarning: PluralText
    public let expansionNote: PluralText
    public let migrated: PluralText
    public let recoveryReminder: String
    public let valuesStillInFile: TextTemplate
    public let fileChanged: String
    public let alreadyInVault: PluralText
    public let weakPassphrase: TextTemplate
    public let wrongPassphrase: String

    public static let spanish = VaultTexts(
        reasonRun: PluralText(
            one: "usar {count} secreto de {project} en el panel {pane}",
            other: "usar {count} secretos de {project} en el panel {pane}"),
        reasonPanel: "abrir el baúl de secretos",
        reasonReveal: "mostrar {name}",
        reasonMigrate: PluralText(
            one: "guardar {count} secreto de {file} en el baúl", other: "guardar {count} secretos de {file} en el baúl"),
        reasonExport: "exportar una copia de recuperación del baúl",
        reasonImport: "importar una copia de recuperación al baúl",
        runMissing: "smalti: falta {references} en el baúl de {project}. Añádelo desde ⌘K «Baúl de secretos…».",
        runConflict:
            "smalti: {variables} tiene referencias a entornos distintos ({environments}). Elige uno con --env <entorno>.",
        runUnavailable:
            "smalti: Smalti no está abierto o este proceso no llega a su socket (¿un sandbox?): no se pueden leer los secretos.",
        runCancelled: "smalti: baúl cerrado: se canceló Touch ID.",
        runScreenLocked: "smalti: baúl cerrado: la pantalla está bloqueada.",
        runUntrusted: "smalti: Smalti solo entrega secretos al comando smalti de su propia app.",
        runDisabled: "smalti: el baúl está desactivado ([vault] enabled = false); {references} no se resolvió.",
        runFailed: "smalti: no se pudo leer el baúl: {cause}.",
        runNotFound: "smalti: no se encontró {program}.",
        runUsage: "uso: smalti run [--env <entorno>] [--env-file <archivo>]… [--] <programa> [argumentos…]",
        gitHistoryWarning:
            "Este archivo está en el historial de git: los valores siguen en .git. Cambia esas credenciales.",
        tooShortWarning: PluralText(
            one: "{names} es demasiado corto para enmascararlo en la salida.",
            other: "{names} son demasiado cortos para enmascararlos en la salida."),
        expansionNote: PluralText(
            one: "{names} usa $VARIABLE y se queda en el archivo.",
            other: "{names} usan $VARIABLE y se quedan en el archivo."
        ),
        migrated: PluralText(
            one: "{count} secreto de {file} está en el baúl", other: "{count} secretos de {file} están en el baúl"),
        recoveryReminder:
            "El baúl es ahora la única copia de esos secretos. Exporta una copia de recuperación desde ⌘K por si cambias de Mac.",
        valuesStillInFile:
            "El valor de {names} sigue escrito en otra parte del archivo (¿un comentario?). Bórralo y vuelve a intentarlo.",
        fileChanged: "El archivo cambió desde que se abrió la confirmación. Vuelve a abrirla.",
        alreadyInVault: PluralText(
            one: "{names} ya está en el baúl con otro valor: cambia el entorno (⇥) o exclúyela.",
            other: "{names} ya están en el baúl con otro valor: cambia el entorno (⇥) o exclúyelas."),
        weakPassphrase: "La frase debe tener al menos {count} caracteres.",
        wrongPassphrase: "La frase no abre esta copia de recuperación.")

    public static let english = VaultTexts(
        reasonRun: PluralText(
            one: "use {count} secret of {project} in the pane {pane}",
            other: "use {count} secrets of {project} in the pane {pane}"),
        reasonPanel: "open the secrets vault",
        reasonReveal: "show {name}",
        reasonMigrate: PluralText(
            one: "store {count} secret from {file} in the vault",
            other: "store {count} secrets from {file} in the vault"),
        reasonExport: "export a recovery copy of the vault",
        reasonImport: "import a recovery copy into the vault",
        runMissing: "smalti: {references} is missing from the vault of {project}. Add it from ⌘K “Secrets Vault…”.",
        runConflict:
            "smalti: {variables} has references to different environments ({environments}). Pick one with --env <environment>.",
        runUnavailable:
            "smalti: Smalti is not open or this process cannot reach its socket (a sandbox?): the secrets cannot be read.",
        runCancelled: "smalti: vault closed: Touch ID was cancelled.",
        runScreenLocked: "smalti: vault closed: the screen is locked.",
        runUntrusted: "smalti: Smalti only hands secrets to the smalti command of its own app.",
        runDisabled: "smalti: the vault is turned off ([vault] enabled = false); {references} was not resolved.",
        runFailed: "smalti: the vault could not be read: {cause}.",
        runNotFound: "smalti: {program} was not found.",
        runUsage: "usage: smalti run [--env <environment>] [--env-file <file>]… [--] <program> [arguments…]",
        gitHistoryWarning: "This file is in git's history: the values are still in .git. Rotate those credentials.",
        tooShortWarning: PluralText(
            one: "{names} is too short to be masked in the output.",
            other: "{names} are too short to be masked in the output."),
        expansionNote: PluralText(
            one: "{names} uses $VARIABLE and stays in the file.", other: "{names} use $VARIABLE and stay in the file."),
        migrated: PluralText(
            one: "{count} secret from {file} is in the vault", other: "{count} secrets from {file} are in the vault"),
        recoveryReminder:
            "The vault is now the only copy of those secrets. Export a recovery copy from ⌘K in case you change Macs.",
        valuesStillInFile:
            "The value of {names} is still written elsewhere in the file (a comment?). Remove it and try again.",
        fileChanged: "The file changed since the confirmation opened. Open it again.",
        alreadyInVault: PluralText(
            one: "{names} is already in the vault with another value: change the environment (⇥) or exclude it.",
            other: "{names} are already in the vault with other values: change the environment (⇥) or exclude them."),
        weakPassphrase: "The passphrase needs at least {count} characters.",
        wrongPassphrase: "The passphrase does not open this recovery copy.")

    public static func texts(_ language: InterfaceLanguage) -> VaultTexts {
        language == .english ? english : spanish
    }
}
