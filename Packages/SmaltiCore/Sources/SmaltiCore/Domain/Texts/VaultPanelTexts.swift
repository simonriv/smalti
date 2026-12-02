/// F11: the vault panel's words (`docs/specs/F11-assets/mockup.html`).
public struct VaultPanelTexts: Sendable, Equatable {
    public let title: String
    public let secretsTab: String
    public let auditTab: String
    public let openFor: TextTemplate
    public let open: String
    public let closed: String
    public let scope: TextTemplate
    public let secrets: PluralText
    public let changed: TextTemplate
    public let used: TextTemplate
    public let neverUsed: String
    public let hides: TextTemplate
    public let tooShort: String
    public let addIn: TextTemplate
    public let otherProjects: String
    public let notFound: TextTemplate
    public let reassignHint: TextTemplate
    public let copied: TextTemplate
    public let confirmDelete: TextTemplate
    public let emptyTitle: TextTemplate
    public let emptyBody: String
    public let lockedTitle: String
    public let lockedBody: TextTemplate
    /// `{closes}` of `lockedBody`: after `unlock_minutes`, or right after each use when it is 0.
    public let closesAfter: TextTemplate
    public let closesAtOnce: String
    /// Keys: (key, label) as the footer shows them.
    public let secretKeys: [VaultKeyHint]
    public let emptyKeys: [VaultKeyHint]
    public let lockedKeys: [VaultKeyHint]
    public let auditKeys: [VaultKeyHint]
    public let editKeys: [VaultKeyHint]
    public let audit: VaultAuditTexts
    public let time: TimeTexts
    public let notices: VaultPanelNotices
    public let files: VaultFileTexts
    public let migration: VaultMigrationTexts
    /// The CLI's words the panel shares (the recovery copy's passphrase).
    public let vault: VaultTexts

    /// The footer's line for a failed action, without the CLI's "smalti:" prefix.
    public func message(for error: VaultError) -> String {
        switch error {
        case .cancelled: notices.cancelled
        case .screenLocked: notices.screenLocked
        case .disabled: notices.disabled
        case .weakPassphrase: vault.weakPassphrase(["count": String(RecoveryCopy.minimumPassphraseLength)])
        case .wrongPassphrase: vault.wrongPassphrase
        case .unreadable(let operation, let cause): notices.failed(["cause": operation + ": " + cause])
        case .fileChanged: vault.fileChanged
        case .valuesStillInFile(let names): vault.valuesStillInFile(["names": names.joined(separator: ", ")])
        case .alreadyInVault(let names): vault.alreadyInVault(names.count, ["names": names.joined(separator: ", ")])
        default: notices.failed(["cause": ResolveSecrets.code(of: error)])
        }
    }

    public static let spanish = VaultPanelTexts(
        title: "Baúl de secretos", secretsTab: "Secretos", auditTab: "Auditoría",
        openFor: "Abierto · se cierra en {minutes} min", open: "Abierto", closed: "Cerrado",
        scope: "{path} · repo principal y sus worktrees",
        secrets: PluralText(one: "{count} secreto", other: "{count} secretos"), changed: "cambiado {when}",
        used: "usado {when}", neverUsed: "sin usar", hides: "se oculta en {seconds} s",
        tooShort: "demasiado corto para enmascararlo en la salida", addIn: "Añadir en {env}",
        otherProjects: "Otros proyectos", notFound: "{path} · no encontrado",
        reassignHint: "⌘K «Reasignar a {name}…»", copied: "Copiado · se borra en {seconds} s",
        confirmDelete: "⌘⌫ otra vez para borrar {name}", emptyTitle: "{name} no tiene secretos en el baúl",
        emptyBody:
            "Migra un .env: los valores pasan al baúl y el archivo se queda con referencias smalti://…. Después, "
            + "smalti run -- npm test los inyecta solo a ese proceso y los enmascara en su salida.",
        lockedTitle: "El baúl está cerrado",
        lockedBody: TextTemplate(
            "Los nombres y los valores están cifrados con una llave de la Secure Enclave de este Mac. Se abre con "
                + "Touch ID (o la contraseña del Mac) y {closes}, al bloquear la pantalla o al dormir el Mac."),
        closesAfter: "se cierra a los {minutes} min", closesAtOnce: "no queda abierto",
        secretKeys: [
            .init("↵", "cambiar"), .init("espacio", "revelar"), .init("⌘C", "copiar"), .init("⌘⌫", "borrar"),
            .init("⇥", "auditoría"), .init("esc", "cerrar"),
        ],
        emptyKeys: [
            .init("↑↓", "elegir"), .init("↵", "migrar"), .init("↵ en la fila vacía", "añadir"), .init("esc", "cerrar"),
        ],
        lockedKeys: [.init("↵", "abrir con Touch ID"), .init("esc", "cerrar")],
        auditKeys: [.init("↑↓", "elegir"), .init("⌘C", "copiar fila"), .init("⇥", "secretos"), .init("esc", "cerrar")],
        editKeys: [.init("↵", "guardar"), .init("esc", "cancelar")],
        audit: .spanish, time: .spanish, notices: .spanish, files: .spanish, migration: .spanish, vault: .spanish)

    public static let english = VaultPanelTexts(
        title: "Secrets Vault", secretsTab: "Secrets", auditTab: "Audit", openFor: "Open · closes in {minutes} min",
        open: "Open", closed: "Closed", scope: "{path} · main repository and its worktrees",
        secrets: PluralText(one: "{count} secret", other: "{count} secrets"), changed: "changed {when}",
        used: "used {when}", neverUsed: "never used", hides: "hides in {seconds} s",
        tooShort: "too short to be masked in the output", addIn: "Add to {env}", otherProjects: "Other projects",
        notFound: "{path} · not found", reassignHint: "⌘K “Reassign to {name}…”",
        copied: "Copied · cleared in {seconds} s", confirmDelete: "⌘⌫ again to delete {name}",
        emptyTitle: "{name} has no secrets in the vault",
        emptyBody:
            "Migrate a .env: the values move to the vault and the file keeps smalti://… references. Then "
            + "smalti run -- npm test injects them into that process only and masks them in its output.",
        lockedTitle: "The vault is closed",
        lockedBody: TextTemplate(
            "Names and values are encrypted with a key in this Mac’s Secure Enclave. It opens with Touch ID (or the "
                + "Mac’s password) and {closes}, when the screen locks or when the Mac sleeps."),
        closesAfter: "closes after {minutes} min", closesAtOnce: "does not stay open",
        secretKeys: [
            .init("↵", "change"), .init("space", "reveal"), .init("⌘C", "copy"), .init("⌘⌫", "delete"),
            .init("⇥", "audit"), .init("esc", "close"),
        ],
        emptyKeys: [
            .init("↑↓", "choose"), .init("↵", "migrate"), .init("↵ on the empty row", "add"), .init("esc", "close"),
        ],
        lockedKeys: [.init("↵", "open with Touch ID"), .init("esc", "close")],
        auditKeys: [.init("↑↓", "choose"), .init("⌘C", "copy row"), .init("⇥", "secrets"), .init("esc", "close")],
        editKeys: [.init("↵", "save"), .init("esc", "cancel")],
        audit: .english, time: .english, notices: .english, files: .english, migration: .english, vault: .english)

    public static func texts(_ language: InterfaceLanguage) -> VaultPanelTexts {
        language == .english ? .english : .spanish
    }
}

/// F11: the audit tab's words.
public struct VaultAuditTexts: Sendable, Equatable {
    public let launches: PluralText
    public let denials: PluralText
    public let agent: String
    public let person: String
    public let exit: TextTemplate
    public let signal: TextTemplate
    public let masked: PluralText
    /// By the audit's denial code (`ResolveSecrets.code(of:)`); anything else is `deniedOther`.
    public let denied: [String: String]
    public let deniedOther: TextTemplate

    public static let spanish = VaultAuditTexts(
        launches: PluralText(one: "{count} lanzamiento", other: "{count} lanzamientos"),
        denials: PluralText(one: "{count} denegado", other: "{count} denegados"), agent: "agente",
        person: "persona", exit: "salida {code}", signal: "salida {name}",
        masked: PluralText(one: "enmascarado {count} vez", other: "enmascarado {count} veces"),
        denied: [
            "untrustedCaller": "denegado: no es el smalti de Smalti", "cancelled": "Touch ID cancelado · 77",
            "screenLocked": "pantalla bloqueada · 77", "disabled": "baúl desactivado",
            "missing": "falta un secreto",
        ],
        deniedOther: "denegado: {code}")

    public static let english = VaultAuditTexts(
        launches: PluralText(one: "{count} launch", other: "{count} launches"),
        denials: PluralText(one: "{count} denied", other: "{count} denied"), agent: "agent", person: "person",
        exit: "exit {code}", signal: "exit {name}",
        masked: PluralText(one: "masked {count} time", other: "masked {count} times"),
        denied: [
            "untrustedCaller": "denied: not Smalti’s smalti", "cancelled": "Touch ID cancelled · 77",
            "screenLocked": "screen locked · 77", "disabled": "vault turned off", "missing": "a secret is missing",
        ],
        deniedOther: "denied: {code}")
}

/// A key in a footer and what it does.
public struct VaultKeyHint: Equatable, Sendable {
    public let key: String
    public let label: String

    public init(_ key: String, _ label: String) {
        self.key = key
        self.label = label
    }
}

/// F11: the panel's footer notices and its fields' prompts.
public struct VaultPanelNotices: Sendable, Equatable {
    public let cancelled: String
    public let screenLocked: String
    public let disabled: String
    public let failed: TextTemplate
    public let invalidName: TextTemplate
    public let saved: TextTemplate
    public let deleted: TextTemplate
    public let reassigned: TextTemplate
    public let exported: TextTemplate
    public let imported: PluralText
    public let newName: TextTemplate
    public let newValue: TextTemplate
    public let newEnvironment: String
    public let exportPrompt: String
    public let importPrompt: String

    public static let spanish = VaultPanelNotices(
        cancelled: "Se canceló Touch ID.", screenLocked: "La pantalla está bloqueada.",
        disabled: "El baúl está desactivado ([vault] enabled = false).", failed: "No se pudo: {cause}.",
        invalidName: "«{name}» no vale como nombre: letras, números y _, sin empezar por número.",
        saved: "{name} guardado", deleted: "{name} borrado", reassigned: "Los secretos de {path} pasaron a {name}",
        exported: "Copia de recuperación guardada en {path}",
        imported: PluralText(one: "{count} secreto importado", other: "{count} secretos importados"),
        newName: "nombre de la variable en {env}", newValue: "valor de {name}",
        newEnvironment: "entorno al que migrar (default, production…)",
        exportPrompt: "frase para la copia de recuperación (12 caracteres o más)",
        importPrompt: "frase de la copia de recuperación")

    public static let english = VaultPanelNotices(
        cancelled: "Touch ID was cancelled.", screenLocked: "The screen is locked.",
        disabled: "The vault is turned off ([vault] enabled = false).", failed: "Could not: {cause}.",
        invalidName: "“{name}” is not a valid name: letters, digits and _, not starting with a digit.",
        saved: "{name} saved", deleted: "{name} deleted", reassigned: "The secrets of {path} moved to {name}",
        exported: "Recovery copy saved to {path}",
        imported: PluralText(one: "{count} secret imported", other: "{count} secrets imported"),
        newName: "variable name in {env}", newValue: "value of {name}",
        newEnvironment: "environment to migrate to (default, production…)",
        exportPrompt: "passphrase for the recovery copy (12 characters or more)",
        importPrompt: "passphrase of the recovery copy")
}

/// F11: how ⌘K and the empty panel name a `.env` that can be migrated.
public struct VaultFileTexts: Sendable, Equatable {
    public let migrate: TextTemplate
    public let variables: PluralText
    public let template: String
    public let filesOf: TextTemplate

    /// "6 variables · default", or the template's "plantilla · no se migra".
    public func detail(_ file: MigratableEnvFile) -> String {
        guard let environment = file.environment else { return template }
        return variables(file.variables, ["env": environment])
    }

    public static let spanish = VaultFileTexts(
        migrate: "Migrar {file} al baúl",
        variables: PluralText(one: "{count} variable · {env}", other: "{count} variables · {env}"),
        template: "plantilla · no se migra", filesOf: "Archivos de {name}")

    public static let english = VaultFileTexts(
        migrate: "Migrate {file} to the vault",
        variables: PluralText(one: "{count} variable · {env}", other: "{count} variables · {env}"),
        template: "template · not migrated", filesOf: "Files in {name}")
}

/// F11: the migration card (`mockup.html?view=migrate`).
public struct VaultMigrationTexts: Sendable, Equatable {
    public let subtitle: TextTemplate
    public let variables: PluralText
    public let keep: String
    public let keys: [VaultKeyHint]

    public static let spanish = VaultMigrationTexts(
        subtitle: "{path} · {variables} · entorno {env}",
        variables: PluralText(one: "{count} variable", other: "{count} variables"), keep: "se queda en el archivo",
        keys: [
            .init("↵", "migrar con Touch ID"), .init("espacio", "excluir"), .init("⇥", "entorno"),
            .init("esc", "cancelar"),
        ])

    public static let english = VaultMigrationTexts(
        subtitle: "{path} · {variables} · environment {env}",
        variables: PluralText(one: "{count} variable", other: "{count} variables"), keep: "stays in the file",
        keys: [
            .init("↵", "migrate with Touch ID"), .init("space", "exclude"), .init("⇥", "environment"),
            .init("esc", "cancel"),
        ])
}
