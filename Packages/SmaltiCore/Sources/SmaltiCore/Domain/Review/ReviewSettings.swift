/// `[review]` in `config.toml` (spec F10): whether integration commands wait for a review, the branches the change
/// is compared against (the first that exists wins) and extra command prefixes that count as integrating.
public struct ReviewSettings: Equatable, Sendable {
    public let isEnabled: Bool
    public let baseBranches: [String]
    public let commands: [String]

    /// An empty list would leave no base to compare against, so it keeps the standard ones.
    public init(isEnabled: Bool, baseBranches: [String], commands: [String]) {
        self.isEnabled = isEnabled
        self.baseBranches = baseBranches.isEmpty ? Self.standardBaseBranches : baseBranches
        self.commands = commands.map(Self.collapsed).filter { !$0.isEmpty }
    }

    public static let standardBaseBranches = ["develop", "main", "master"]
    public static let standard = ReviewSettings(isEnabled: false, baseBranches: standardBaseBranches, commands: [])

    private static func collapsed(_ command: String) -> String {
        command.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
    }
}
