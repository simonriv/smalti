import Foundation

/// What the person changed on the migration card: variables left in the file, another environment, the row chosen.
public struct MigrationCardState: Equatable, Sendable {
    public var excluded: Set<SecretName>
    public var environment: VaultEnvironment?
    public var selection: Int

    public init(excluded: Set<SecretName> = [], environment: VaultEnvironment? = nil, selection: Int = 0) {
        self.excluded = excluded
        self.environment = environment
        self.selection = selection
    }
}

public struct MigrationCardContext: Sendable {
    public let displayPath: String
    public let texts: VaultPanelTexts

    public init(displayPath: String, texts: VaultPanelTexts) {
        self.displayPath = displayPath
        self.texts = texts
    }
}

/// The confirmation before a `.env` moves to the vault (spec F11 «Migrar un .env», `mockup.html?view=migrate`):
/// names and their references, never values; the git warning and the short values in the waiting amber.
public struct MigrationCard: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public let name: String
        public let detail: String
        public let isIncluded: Bool

        public init(name: String, detail: String, isIncluded: Bool) {
            self.name = name
            self.detail = detail
            self.isIncluded = isIncluded
        }
    }

    public struct Note: Equatable, Sendable {
        public let text: String
        /// Drawn with the waiting amber; otherwise the stopped dot.
        public let isWarning: Bool

        public init(text: String, isWarning: Bool) {
            self.text = text
            self.isWarning = isWarning
        }
    }

    public let title: String
    public let subtitle: String
    public let rows: [Row]
    public let notes: [Note]
    public let keys: [VaultKeyHint]

    public static func make(_ preview: MigrationPreview, state: MigrationCardState, context: MigrationCardContext)
        -> MigrationCard
    {
        let texts = context.texts
        let environment = state.environment ?? preview.environment
        let fileName = String(preview.path.split(separator: "/").last ?? "")
        let rows = preview.names.map { name in
            let isIncluded = !state.excluded.contains(name)
            let reference = SecretReference(environment: environment, name: name).text
            return Row(name: name.raw, detail: isIncluded ? reference : texts.migration.keep, isIncluded: isIncluded)
        }
        let subtitle = texts.migration.subtitle([
            "path": context.displayPath, "variables": texts.migration.variables(preview.names.count),
            "env": environment.raw,
        ])
        return MigrationCard(
            title: texts.files.migrate(["file": fileName]), subtitle: subtitle, rows: rows,
            notes: notes(preview, excluded: state.excluded, texts: texts.vault), keys: texts.migration.keys)
    }

    private static func notes(_ preview: MigrationPreview, excluded: Set<SecretName>, texts: VaultTexts) -> [Note] {
        var notes: [Note] = []
        if preview.isInGitHistory { notes.append(Note(text: texts.gitHistoryWarning, isWarning: true)) }
        let short = preview.tooShort.filter { !excluded.contains($0) }.map(\.raw)
        if !short.isEmpty {
            notes.append(
                Note(
                    text: texts.tooShortWarning(short.count, ["names": short.joined(separator: ", ")]), isWarning: true)
            )
        }
        let expansions = preview.expansions.map(\.raw)
        if !expansions.isEmpty {
            notes.append(
                Note(
                    text: texts.expansionNote(expansions.count, ["names": expansions.joined(separator: ", ")]),
                    isWarning: false))
        }
        return notes
    }

    /// "5 secretos de .env están en el baúl", and the first time the reminder of the recovery copy.
    public static func done(_ count: Int, file: String, isFirst: Bool, texts: VaultPanelTexts) -> String {
        let line = texts.vault.migrated(count, ["file": file])
        return isFirst ? line + ". " + texts.vault.recoveryReminder : line
    }
}
