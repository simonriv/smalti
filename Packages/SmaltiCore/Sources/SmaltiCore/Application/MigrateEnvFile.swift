import Foundation

/// What the migration's confirmation shows (spec F11): names, never values.
public struct MigrationPreview: Equatable, Sendable {
    public let path: String
    public let project: ProjectKey
    public let environment: VaultEnvironment
    /// What would move to the vault, sorted.
    public let names: [SecretName]
    /// Values that use `$NAME`: they stay in the file.
    public let expansions: [SecretName]
    /// Values shorter than `SecretVariants.minimumLength`: stored, but they cannot be masked.
    public let tooShort: [SecretName]
    public let isInGitHistory: Bool
    let bytes: [UInt8]

    public init(
        path: String, project: ProjectKey, environment: VaultEnvironment, names: [SecretName],
        expansions: [SecretName], tooShort: [SecretName], isInGitHistory: Bool, bytes: [UInt8] = []
    ) {
        self.path = path
        self.project = project
        self.environment = environment
        self.names = names
        self.expansions = expansions
        self.tooShort = tooShort
        self.isInGitHistory = isInGitHistory
        self.bytes = bytes
    }
}

/// Moves a `.env`'s values to the vault and leaves references in the file (spec F11, C2). The order never loses a
/// secret: check the rewrite → write and verify the vault → write the file → read it back. A failure before the
/// file is written leaves it untouched.
@MainActor
public final class MigrateEnvFile {
    private let session: VaultSession
    private let files: any EnvFiles
    private let now: () -> Date

    public init(session: VaultSession, files: any EnvFiles, now: @escaping () -> Date) {
        self.session = session
        self.files = files
        self.now = now
    }

    public func preview(file path: String, project: ProjectKey) async throws(VaultError) -> MigrationPreview {
        let bytes = try files.read(path)
        let fileName = String(path.split(separator: "/").last ?? "")
        guard let environment = EnvFileKind.environment(forFileNamed: fileName),
            let plan = EnvMigration.plan(
                file: EnvFile(bytes: bytes), fileName: fileName, excluding: [], environment: nil)
        else { throw .unreadable(operation: "migrate \(path)", cause: "not a .env with secrets") }
        let entries = EnvFile(bytes: bytes).entries
        let expansions = Set(entries.filter { $0.usesExpansion && $0.reference == nil }.map(\.name))
        return MigrationPreview(
            path: path, project: project, environment: environment, names: plan.secrets.keys.sorted(),
            expansions: expansions.sorted(),
            tooShort: plan.secrets.filter { $0.value.utf8.count < SecretVariants.minimumLength }.keys.sorted(),
            isInGitHistory: await files.isInGitHistory(path), bytes: bytes)
    }

    /// The `.env*` files in a checkout's root with what each would migrate (spec F11: ⌘K «Migrar <archivo> al
    /// baúl»). A template is listed with its variables and no environment; a file with nothing left to move is not.
    public func files(in folder: String) -> [MigratableEnvFile] {
        files.names(in: folder).filter { $0 == ".env" || $0.hasPrefix(".env.") }.sorted().compactMap { name in
            let path = folder.hasSuffix("/") ? folder + name : folder + "/" + name
            guard let bytes = try? files.read(path) else { return nil }
            let file = EnvFile(bytes: bytes)
            guard let environment = EnvFileKind.environment(forFileNamed: name) else {
                return MigratableEnvFile(path: path, variables: file.entries.count, environment: nil)
            }
            let count =
                EnvMigration.plan(file: file, fileName: name, excluding: [], environment: nil)?.secrets.count ?? 0
            return count == 0 ? nil : MigratableEnvFile(path: path, variables: count, environment: environment.raw)
        }
    }

    /// Returns how many secrets moved.
    public func run(
        _ preview: MigrationPreview, excluding excluded: Set<SecretName>, environment: VaultEnvironment?,
        reason: String
    ) async throws(VaultError) -> Int {
        let current = try files.read(preview.path)
        guard current == preview.bytes else { throw .fileChanged(preview.path) }
        let fileName = String(preview.path.split(separator: "/").last ?? "")
        guard
            let plan = EnvMigration.plan(
                file: EnvFile(bytes: current), fileName: fileName, excluding: excluded,
                environment: environment ?? preview.environment)
        else { throw .unreadable(operation: "migrate \(preview.path)", cause: "not a .env") }
        let leftovers = plan.leftovers(in: plan.rewritten)
        guard leftovers.isEmpty else { throw .valuesStillInFile(leftovers.map(\.raw)) }
        let date = now()
        try await session.update(reason: reason) { (vault) throws(VaultError) in
            // Final review: `.env.local` after `.env` (both `default`) must not overwrite a value silently.
            let taken = plan.secrets.filter { name, value in
                let stored = vault.record(
                    SecretReference(environment: plan.environment, name: name), in: preview.project)
                return stored.map { $0.value != Array(value.utf8) } ?? false
            }
            guard taken.isEmpty else { throw .alreadyInVault(taken.map(\.key.raw).sorted()) }
            for (name, value) in plan.secrets {
                let reference = SecretReference(environment: plan.environment, name: name)
                vault.set(Array(value.utf8), for: reference, in: preview.project, at: date)
            }
        }
        // Touch ID may have been up for a while: a line added meanwhile would be lost by the rewrite (review 2, I3).
        guard try files.read(preview.path) == preview.bytes else { throw .fileChanged(preview.path) }
        try files.write(plan.rewritten, to: preview.path)
        let written = try files.read(preview.path)
        guard written == plan.rewritten, plan.leftovers(in: written).isEmpty else {
            throw .unreadable(operation: "verify \(preview.path)", cause: "the file does not hold the references")
        }
        return plan.secrets.count
    }
}
