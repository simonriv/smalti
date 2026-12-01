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

    /// Two entries for the same command, whatever text they show.
    func isSame(as other: ApprovedCommand) -> Bool {
        project == other.project && rule == other.rule && environment == other.environment && digest == other.digest
    }
}
