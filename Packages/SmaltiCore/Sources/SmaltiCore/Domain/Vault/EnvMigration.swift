/// What migrating one `.env` stores and how the file is left (spec F11): every value that is not a reference, not
/// empty, not an expansion and not excluded goes to the vault under the file's environment, and the file keeps
/// `smalti://<environment>/<NAME>` in its place. A repeated name keeps its last value, as `dotenv` does.
public struct EnvMigration: Equatable, Sendable {
    public let environment: VaultEnvironment
    public let secrets: [SecretName: String]
    public let rewritten: [UInt8]

    /// `nil` for a template (`.env.example`…) or a file that is not a `.env`, unless `environment` is given.
    public static func plan(
        file: EnvFile, fileName: String, excluding excluded: Set<SecretName>, environment: VaultEnvironment?
    ) -> EnvMigration? {
        guard let environment = environment ?? EnvFileKind.environment(forFileNamed: fileName) else { return nil }
        var secrets: [SecretName: String] = [:]
        for entry in file.entries where isMigratable(entry) && !excluded.contains(entry.name) {
            secrets[entry.name] = entry.value
        }
        let references = secrets.keys.reduce(into: [SecretName: String]()) { result, name in
            result[name] = SecretReference(environment: environment, name: name).text
        }
        return EnvMigration(environment: environment, secrets: secrets, rewritten: file.replacingValues(references))
    }

    /// Names whose value is still in `bytes`: an entry that is not a reference yet, or the value written elsewhere
    /// (a comment) when it is long enough to search for (`SecretVariants.minimumLength`).
    public func leftovers(in bytes: [UInt8]) -> [SecretName] {
        let entries = EnvFile(bytes: bytes).entries
        return secrets.keys.sorted().filter { name in
            let isStillAValue = entries.contains { $0.name == name && $0.reference == nil }
            let value = Array(secrets[name, default: ""].utf8)
            return isStillAValue || (value.count >= SecretVariants.minimumLength && bytes.contains(value))
        }
    }

    private static func isMigratable(_ entry: EnvFile.Entry) -> Bool {
        entry.reference == nil && !entry.value.isEmpty && !entry.usesExpansion
    }
}

/// Which pieces of a secret count as that secret when masking (spec F11).
public enum SecretVariants {
    /// Shorter fragments are too common to mask without hiding ordinary text.
    public static let minimumLength = 6
}
