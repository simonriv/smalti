import Foundation

/// A row of the vault panel: never the value.
public struct SecretSummary: Equatable, Sendable {
    public let reference: SecretReference
    public let changedAt: Date
    public let lastUsedAt: Date?
    /// At least `SecretVariants.minimumLength` bytes: the filter and the masker can find it.
    public let isMaskable: Bool

    public init(reference: SecretReference, changedAt: Date, lastUsedAt: Date?, isMaskable: Bool) {
        self.reference = reference
        self.changedAt = changedAt
        self.lastUsedAt = lastUsedAt
        self.isMaskable = isMaskable
    }
}

/// The vault panel's actions (spec F11). Revealing asks for its own Touch ID even while the vault is open.
@MainActor
public final class ManageSecrets {
    private let session: VaultSession
    private let now: () -> Date

    public init(session: VaultSession, now: @escaping () -> Date) {
        self.session = session
        self.now = now
    }

    public func projects(reason: String) async throws(VaultError) -> [ProjectKey] {
        try await session.read(reason: reason).projects.keys.sorted()
    }

    public func list(_ project: ProjectKey, reason: String) async throws(VaultError) -> [SecretSummary] {
        let environments = try await session.read(reason: reason).projects[project] ?? [:]
        return environments.flatMap { environment, secrets in
            secrets.map { name, record in
                SecretSummary(
                    reference: SecretReference(environment: environment, name: name), changedAt: record.changedAt,
                    lastUsedAt: record.lastUsedAt, isMaskable: record.value.count >= SecretVariants.minimumLength)
            }
        }.sorted { ($0.reference.environment, $0.reference.name) < ($1.reference.environment, $1.reference.name) }
    }

    public func set(_ value: String, for reference: SecretReference, in project: ProjectKey, reason: String)
        async throws(VaultError)
    {
        let date = now()
        try await session.update(reason: reason) { $0.set(Array(value.utf8), for: reference, in: project, at: date) }
    }

    public func delete(_ reference: SecretReference, in project: ProjectKey, reason: String) async throws(VaultError) {
        try await session.update(reason: reason) { $0.remove(reference, in: project) }
    }

    public func reveal(_ reference: SecretReference, in project: ProjectKey, reason: String) async throws(VaultError)
        -> String
    {
        guard let record = try await session.readAuthorized(reason: reason).record(reference, in: project) else {
            throw .missing([reference])
        }
        return String(decoding: record.value, as: UTF8.self)
    }

    /// A project whose folder moved: its secrets go to `new`.
    public func reassign(_ old: ProjectKey, to new: ProjectKey, reason: String) async throws(VaultError) {
        try await session.update(reason: reason) { $0.move(old, to: new) }
    }
}
