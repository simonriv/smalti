/// A secret's name inside an environment (`DATABASE_URL`): ASCII letters, digits, `_`, `.` and `-` (spec F11).
public struct SecretName: Hashable, Comparable, Sendable, Codable {
    public let raw: String

    public init?(_ raw: String) {
        guard VaultIdentifier.isValid(raw) else { return nil }
        self.raw = raw
    }

    public static func < (lhs: SecretName, rhs: SecretName) -> Bool { lhs.raw < rhs.raw }
}

/// A set of secrets of one project (`default`, `production`…), with the same characters as a `SecretName`.
public struct VaultEnvironment: Hashable, Comparable, Sendable, Codable {
    public let raw: String

    public init?(_ raw: String) {
        guard VaultIdentifier.isValid(raw) else { return nil }
        self.raw = raw
    }

    /// The environment of `.env` and `.env.local`.
    public static let standard = VaultEnvironment(trusted: "default")

    private init(trusted raw: String) { self.raw = raw }

    public static func < (lhs: VaultEnvironment, rhs: VaultEnvironment) -> Bool { lhs.raw < rhs.raw }
}

/// What a `.env` holds instead of a value: `smalti://<environment>/<NAME>`, resolved against the vault of the
/// project where `smalti run` runs, so the file names no machine path (spec F11).
public struct SecretReference: Hashable, Sendable, Codable {
    public static let scheme = "smalti://"

    public let environment: VaultEnvironment
    public let name: SecretName

    public init(environment: VaultEnvironment, name: SecretName) {
        self.environment = environment
        self.name = name
    }

    public init?(parsing text: String) {
        guard text.hasPrefix(Self.scheme) else { return nil }
        let parts = text.dropFirst(Self.scheme.count).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let environment = VaultEnvironment(String(parts[0])),
            let name = SecretName(String(parts[1]))
        else { return nil }
        self.init(environment: environment, name: name)
    }

    public var text: String { Self.scheme + environment.raw + "/" + name.raw }
}

enum VaultIdentifier {
    static func isValid(_ raw: String) -> Bool {
        !raw.isEmpty && raw.utf8.allSatisfy(isAllowed)
    }

    private static func isAllowed(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
            UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "."), UInt8(ascii: "-"):
            true
        default: false
        }
    }
}
