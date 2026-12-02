/// A command the user approved for good in a project (spec F7.5 A1): its rule, the environment it ran against and
/// the digest of its exact text. The text itself is kept only redacted, to show it.
public struct ApprovedCommand: Codable, Equatable, Sendable {
    public let project: String
    public let rule: String
    public let environment: EnvironmentKind
    public let digest: String
    public let display: String

    public init(project: String, rule: String, environment: EnvironmentKind, digest: String, display: String) {
        self.project = project
        self.rule = rule
        self.environment = environment
        self.digest = digest
        self.display = display
    }

    /// What tells one entry from another in ⌘K: environment, rule and digest (review 2).
    public var key: String { "\(environment.rawValue):\(digest):\(rule)" }

    /// Two entries for the same command, whatever text they show.
    func isSame(as other: ApprovedCommand) -> Bool {
        project == other.project && rule == other.rule && environment == other.environment && digest == other.digest
    }
}

/// A project as Smalti names it: its root's last folder (review 2: one rule for every text).
public enum ProjectNames {
    public static func name(of root: String) -> String {
        root.split(separator: "/").last.map(String.init) ?? root
    }
}
