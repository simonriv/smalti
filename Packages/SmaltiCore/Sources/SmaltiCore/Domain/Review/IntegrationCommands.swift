/// A command that integrates work (spec F10): its own text and, for git, the `-C` folder it runs in.
public struct IntegrationCommand: Equatable, Sendable {
    public let text: String
    /// As written after `git -C`; the caller resolves it against the hook's working directory.
    public let directory: String?

    public init(text: String, directory: String?) {
        self.text = text
        self.directory = directory
    }
}

/// One kind of integrating command; a new kind is a new type (OCP).
protocol IntegrationCommandRule: Sendable {
    func matches(_ command: SimpleCommand) -> IntegrationCommand?
}

/// Finds the first integrating command in a shell line, nested ones included (`sh -c`, `eval`, `$( … )`).
public enum IntegrationCommands {
    static let builtIn: [any IntegrationCommandRule] = [GitIntegrationRule(), GitHubMergeRule()]

    public static func first(in command: String, settings: ReviewSettings, home: String) -> IntegrationCommand? {
        let rules = builtIn + settings.commands.map { ConfiguredPrefixRule(prefix: $0) }
        for simple in ShellCommandLine.commands(in: command, home: home) {
            if let found = rules.lazy.compactMap({ $0.matches(simple) }).first { return found }
        }
        return nil
    }
}

/// `git push` and `git merge`, past git's global options; a dry run or leaving a merge does not integrate.
struct GitIntegrationRule: IntegrationCommandRule {
    private static let optionsWithValue: Set<String> = ["-C", "-c", "--git-dir", "--work-tree", "--namespace"]
    private static let nonIntegrating: [String: Set<String>] = [
        "push": ["--dry-run", "-n"], "merge": ["--abort", "--quit"],
    ]

    func matches(_ command: SimpleCommand) -> IntegrationCommand? {
        guard command.program == "git" else { return nil }
        var directory: String?
        var index = command.arguments.startIndex
        while index < command.arguments.endIndex, command.arguments[index].hasPrefix("-") {
            let option = command.arguments[index]
            let next = command.arguments.index(after: index)
            if option == "-C", next < command.arguments.endIndex { directory = command.arguments[next] }
            index = Self.optionsWithValue.contains(option) ? command.arguments.index(after: next) : next
        }
        guard index < command.arguments.endIndex, let excluded = Self.nonIntegrating[command.arguments[index]]
        else { return nil }
        let rest = command.arguments[command.arguments.index(after: index)...]
        guard !rest.contains(where: excluded.contains) else { return nil }
        return IntegrationCommand(text: command.rawText, directory: directory)
    }
}

/// `gh pr merge`.
struct GitHubMergeRule: IntegrationCommandRule {
    func matches(_ command: SimpleCommand) -> IntegrationCommand? {
        guard command.program == "gh", command.arguments.starts(with: ["pr", "merge"]) else { return nil }
        return IntegrationCommand(text: command.rawText, directory: nil)
    }
}

/// A prefix from `[review] commands` (`vercel --prod`): the program and then each word, in order.
struct ConfiguredPrefixRule: IntegrationCommandRule {
    let prefix: String

    func matches(_ command: SimpleCommand) -> IntegrationCommand? {
        guard let program = command.program else { return nil }
        let words = prefix.split(separator: " ").map(String.init)
        guard ([program] + command.arguments).starts(with: words) else { return nil }
        return IntegrationCommand(text: command.rawText, directory: nil)
    }
}
