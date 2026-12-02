import Foundation

/// What the vault panel needs to draw the focused pane's project (spec F11 «Panel del baúl»).
public struct VaultPanelInput: Sendable {
    public var project: ProjectKey
    /// The project's folder with `~` for the home.
    public var displayPath: String
    public var isOpen: Bool
    public var expiresAt: Date?
    public var secrets: [SecretSummary]
    public var missing: [MissingVaultProject] = []
    public var revealed: RevealedSecret?
    /// The `.env*` files of the checkout, for the empty view.
    public var files: [MigratableEnvFile] = []
    /// `[vault] unlock_minutes`, for the locked view's text.
    public var unlockMinutes = VaultSettings.standard.unlockMinutes
    public var now: Date

    public init(
        project: ProjectKey, displayPath: String, isOpen: Bool, expiresAt: Date?, secrets: [SecretSummary], now: Date
    ) {
        self.project = project
        self.displayPath = displayPath
        self.isOpen = isOpen
        self.expiresAt = expiresAt
        self.secrets = secrets
        self.now = now
    }
}

/// A `.env*` file of the focused pane's checkout: its variables and the environment it migrates to (nil for a
/// template such as `.env.example`, which is never migrated).
public struct MigratableEnvFile: Equatable, Sendable {
    public let path: String
    public let variables: Int
    public let environment: String?

    public init(path: String, variables: Int, environment: String?) {
        self.path = path
        self.variables = variables
        self.environment = environment
    }

    public var name: String { String(path.split(separator: "/").last ?? "") }
}

/// A project of the vault whose folder no longer exists: ⌘K moves its secrets to the current one.
public struct MissingVaultProject: Equatable, Sendable {
    public let key: ProjectKey
    public let path: String
    public let count: Int

    public init(key: ProjectKey, path: String, count: Int) {
        self.key = key
        self.path = path
        self.count = count
    }
}

/// A value shown for a while after Touch ID.
/// One secret of one project: a reveal belongs to it, never to a row of the same name elsewhere (review 2, M6).
public struct VaultSecretID: Equatable, Sendable {
    public let project: ProjectKey
    public let reference: SecretReference

    public init(_ project: ProjectKey, _ reference: SecretReference) {
        self.project = project
        self.reference = reference
    }
}

public struct RevealedSecret: Equatable, Sendable {
    public let secret: VaultSecretID
    public let value: String
    public let until: Date

    public init(secret: VaultSecretID, value: String, until: Date) {
        self.secret = secret
        self.value = value
        self.until = until
    }

    public var reference: SecretReference { secret.reference }
}

public struct VaultPanelScreen: Equatable, Sendable {
    public enum Body: Equatable, Sendable {
        case locked(title: String, text: String)
        case empty(title: String, text: String, files: [VaultPanelRow], add: VaultPanelRow)
        case rows([VaultPanelRow])
        case audit([VaultAuditRow])
    }

    public let name: String
    public let status: String
    public let isOpen: Bool
    public let subtitle: String
    public let body: Body
    public let keys: [VaultKeyHint]
}

public enum VaultPanelRow: Equatable, Sendable {
    case environment(name: String, count: Int)
    case secret(VaultSecretRow)
    case add(environment: String, title: String)
    case otherProjects(String)
    case missing(title: String, detail: String, hint: String)
    case migrate(path: String, title: String, detail: String)
    case template(title: String, detail: String)

    /// The arrows move between secrets, files to migrate and add rows; titles, templates and missing projects are
    /// text.
    public var isSelectable: Bool {
        switch self {
        case .secret, .add, .migrate: true
        case .environment, .otherProjects, .missing, .template: false
        }
    }
}

public struct VaultSecretRow: Equatable, Sendable {
    public let reference: SecretReference
    public var value = VaultPanel.hiddenValue
    public var isRevealed = false
    public var changed = ""
    public var used = ""
    public var warning: String?
    public var hides: String?

    public init(reference: SecretReference) {
        self.reference = reference
    }
}

/// Builds the panel from the vault's summaries: no value unless one is revealed, and that one only until its time.
public enum VaultPanel {
    public static let hiddenValue = "••••••••••••"
    static let defaultEnvironment = "default"

    public static func screen(_ input: VaultPanelInput, texts: VaultPanelTexts) -> VaultPanelScreen {
        let name = ProjectNames.name(of: input.project.path)
        let scope = texts.scope(["path": input.displayPath])
        guard input.isOpen else {
            return VaultPanelScreen(
                name: name, status: texts.closed, isOpen: false, subtitle: scope,
                body: .locked(title: texts.lockedTitle, text: lockedBody(input, texts: texts)), keys: texts.lockedKeys)
        }
        let status = input.expiresAt.map { texts.openFor(["minutes": String(minutesLeft(until: $0, now: input.now))]) }
        let header = (name: name, status: status ?? texts.open)
        guard !input.secrets.isEmpty else {
            let add = VaultPanelRow.add(
                environment: defaultEnvironment, title: texts.addIn(["env": defaultEnvironment]))
            return VaultPanelScreen(
                name: header.name, status: header.status, isOpen: true, subtitle: scope,
                body: .empty(
                    title: texts.emptyTitle(["name": name]), text: texts.emptyBody,
                    files: input.files.map { fileRow($0, texts: texts.files) }, add: add),
                keys: texts.emptyKeys)
        }
        return VaultPanelScreen(
            name: header.name, status: header.status, isOpen: true,
            subtitle: scope + " · " + texts.secrets(input.secrets.count),
            body: .rows(rows(input, texts: texts) + missingRows(input, name: name, texts: texts)),
            keys: texts.secretKeys)
    }

    private static func lockedBody(_ input: VaultPanelInput, texts: VaultPanelTexts) -> String {
        let closes =
            input.unlockMinutes > 0 ? texts.closesAfter(["minutes": String(input.unlockMinutes)]) : texts.closesAtOnce
        return texts.lockedBody(["closes": closes])
    }

    private static func fileRow(_ file: MigratableEnvFile, texts: VaultFileTexts) -> VaultPanelRow {
        guard file.environment != nil else { return .template(title: file.name, detail: texts.template) }
        return .migrate(path: file.path, title: texts.migrate(["file": file.name]), detail: texts.detail(file))
    }

    /// Whole minutes, rounded up: "se cierra en 8 min" until the last second of the eighth.
    static func minutesLeft(until date: Date, now: Date) -> Int {
        Int((date.timeIntervalSince(now) / 60).rounded(.up))
    }

    private static func rows(_ input: VaultPanelInput, texts: VaultPanelTexts) -> [VaultPanelRow] {
        let environments = Dictionary(grouping: input.secrets, by: \.reference.environment.raw)
        let order = environments.keys.sorted { (rank($0), $0) < (rank($1), $1) }
        return order.flatMap { environment in
            let secrets = environments[environment] ?? []
            return [VaultPanelRow.environment(name: environment, count: secrets.count)]
                + secrets.sorted { $0.reference.name.raw < $1.reference.name.raw }.map {
                    .secret(secretRow($0, input: input, texts: texts))
                }
                + [.add(environment: environment, title: texts.addIn(["env": environment]))]
        }
    }

    /// `default` goes first, the rest by name.
    private static func rank(_ environment: String) -> Int { environment == defaultEnvironment ? 0 : 1 }

    private static func secretRow(_ summary: SecretSummary, input: VaultPanelInput, texts: VaultPanelTexts)
        -> VaultSecretRow
    {
        var row = VaultSecretRow(reference: summary.reference)
        row.changed = texts.changed(["when": ago(summary.changedAt, input.now, texts)])
        row.used = summary.lastUsedAt.map { texts.used(["when": ago($0, input.now, texts)]) } ?? texts.neverUsed
        row.warning = summary.isMaskable ? nil : texts.tooShort
        if let revealed = input.revealed, revealed.secret == VaultSecretID(input.project, summary.reference),
            revealed.until > input.now
        {
            row.value = revealed.value
            row.isRevealed = true
            let seconds = Int(revealed.until.timeIntervalSince(input.now).rounded(.up))
            row.hides = texts.hides(["seconds": String(seconds)])
        }
        return row
    }

    private static func missingRows(_ input: VaultPanelInput, name: String, texts: VaultPanelTexts)
        -> [VaultPanelRow]
    {
        guard !input.missing.isEmpty else { return [] }
        return [.otherProjects(texts.otherProjects)]
            + input.missing.map {
                .missing(
                    title: texts.notFound(["path": $0.path]), detail: texts.secrets($0.count),
                    hint: texts.reassignHint(["name": name]))
            }
    }

    private static func ago(_ date: Date, _ now: Date, _ texts: VaultPanelTexts) -> String {
        ObservatoryFormat.ago(now.timeIntervalSince(date), texts: texts.time)
    }
}

/// The vault panel's and the migration card's keys. A held key repeats only the arrows (review 2, I4): ↵ migrating
/// a card nobody saw, a second ⌘⌫ deleting without a real confirmation, space asking Touch ID again and again.
public enum VaultPanelKey: CaseIterable, Equatable, Sendable {
    case up, down, open, space, copy, delete, tab, close

    public func accepts(isRepeat: Bool) -> Bool {
        !isRepeat || self == .up || self == .down
    }
}
