import Foundation

/// A project in the vault: the real path of its main repository (worktrees share it), or of the pane's folder
/// without git (spec F11).
public struct ProjectKey: Hashable, Comparable, Codable, Sendable {
    public let path: String

    public init(path: String) { self.path = path }

    public static func < (lhs: ProjectKey, rhs: ProjectKey) -> Bool { lhs.path < rhs.path }
}

/// A secret's value and when it changed and was last handed to a process.
public struct SecretRecord: Equatable, Codable, Sendable {
    public var value: [UInt8]
    public var changedAt: Date
    public var lastUsedAt: Date?

    public init(value: [UInt8], changedAt: Date, lastUsedAt: Date? = nil) {
        self.value = value
        self.changedAt = changedAt
        self.lastUsedAt = lastUsedAt
    }
}

/// The vault's content once decrypted: projects → environments → secrets. It only lives in memory.
public struct Vault: Equatable, Codable, Sendable {
    public typealias Environments = [VaultEnvironment: [SecretName: SecretRecord]]

    public private(set) var projects: [ProjectKey: Environments]

    public init(projects: [ProjectKey: Environments] = [:]) { self.projects = projects }

    public static let empty = Vault()

    public func record(_ reference: SecretReference, in project: ProjectKey) -> SecretRecord? {
        projects[project]?[reference.environment]?[reference.name]
    }

    public mutating func set(_ value: [UInt8], for reference: SecretReference, in project: ProjectKey, at date: Date) {
        let lastUse = record(reference, in: project)?.lastUsedAt
        projects[project, default: [:]][reference.environment, default: [:]][reference.name] = SecretRecord(
            value: value, changedAt: date, lastUsedAt: lastUse)
    }

    public mutating func remove(_ reference: SecretReference, in project: ProjectKey) {
        projects[project]?[reference.environment]?[reference.name] = nil
        if projects[project]?[reference.environment]?.isEmpty == true {
            projects[project]?[reference.environment] = nil
        }
        if projects[project]?.isEmpty == true { projects[project] = nil }
    }

    public mutating func markUsed(_ references: some Sequence<SecretReference>, in project: ProjectKey, at date: Date) {
        for reference in references where record(reference, in: project) != nil {
            projects[project]?[reference.environment]?[reference.name]?.lastUsedAt = date
        }
    }

    /// Moves every secret of `old` to `new`; on a clash the most recently changed value stays.
    public mutating func move(_ old: ProjectKey, to new: ProjectKey) {
        guard old != new, let moved = projects.removeValue(forKey: old) else { return }
        for (environment, secrets) in moved {
            for (name, record) in secrets {
                let current = projects[new]?[environment]?[name]
                if current.map({ $0.changedAt < record.changedAt }) ?? true {
                    projects[new, default: [:]][environment, default: [:]][name] = record
                }
            }
        }
    }

    /// Takes every record of `other` that is newer than (or missing from) this vault; returns how many it took.
    @discardableResult
    public mutating func merge(_ other: Vault) -> Int {
        var taken = 0
        for (project, environments) in other.projects {
            for (environment, secrets) in environments {
                for (name, record) in secrets {
                    let current = projects[project]?[environment]?[name]
                    guard current.map({ $0.changedAt < record.changedAt }) ?? true else { continue }
                    projects[project, default: [:]][environment, default: [:]][name] = record
                    taken += 1
                }
            }
        }
        return taken
    }

    /// Every value with the reference that replaces it, for the masker.
    public var maskable: [(value: [UInt8], replacement: String)] {
        projects.values.flatMap { environments in
            environments.flatMap { environment, secrets in
                secrets.map { name, record in
                    (record.value, SecretReference(environment: environment, name: name).text)
                }
            }
        }
    }
}

/// Why the vault did not give what was asked, with enough context to say it (spec F11).
public enum VaultError: Error, Equatable, Sendable {
    /// Touch ID (or the Mac's password) was cancelled.
    case cancelled
    case screenLocked
    /// `[vault] enabled = false`.
    case disabled
    /// The request did not come from the `smalti` in Smalti's bundle.
    case untrustedCaller
    case missing([SecretReference])
    /// A variable has references to different environments; `--env` chooses.
    case conflict([String])
    /// A file or key could not be read or written.
    case unreadable(operation: String, cause: String)
    /// The sealed data or the wrapped key was altered or belongs to another key.
    case tampered
    /// Recovery copy with the wrong passphrase.
    case wrongPassphrase
    /// A recovery passphrase shorter than `RecoveryCopy.minimumPassphraseLength`.
    case weakPassphrase
    /// A migration would leave these values in the file (in a comment, for instance).
    case valuesStillInFile([String])
    /// The `.env` changed between the confirmation and the migration.
    case fileChanged(String)
    /// A migration would overwrite these variables, already in the vault with another value (final review).
    case alreadyInVault([String])
}
