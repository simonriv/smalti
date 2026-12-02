/// What «aprobar siempre» did (A1).
public enum ApproveAlwaysOutcome: Equatable, Sendable {
    /// Approved and remembered in its project.
    case remembered
    /// Approved, but not remembered: the CLI cut the command, or nothing remembers.
    case approvedOnly
    case nothingWaiting
    /// The card changed a moment ago: the key press was meant for the previous command.
    case tooSoon
}

/// «Aprobar siempre en este proyecto» (spec F7.5 A1): a command matches when its project, rule, environment and
/// exact text are the ones approved. Every failure of the store is thrown: the caller asks with the card. The store
/// is read once and kept in memory (review 2: ⌘K asks on every key); Smalti is its only writer.
@MainActor
public final class RememberedApprovals {
    private let store: any ApprovedCommands
    private let digest: any CommandDigest
    private var cached: [ApprovedCommand]?

    public init(store: any ApprovedCommands, digest: any CommandDigest) {
        self.store = store
        self.digest = digest
    }

    public func isRemembered(_ command: String, subject: ApprovalSubject, project: String)
        throws(ApprovedCommandsError) -> Bool
    {
        let key = try entry(command, subject: subject, project: project)
        return try all().contains { $0.isSame(as: key) }
    }

    public func remember(_ command: String, subject: ApprovalSubject, project: String)
        throws(ApprovedCommandsError)
    {
        let key = try entry(command, subject: subject, project: project)
        let current = try all()
        guard !current.contains(where: { $0.isSame(as: key) }) else { return }
        try write(current + [key])
    }

    public func entries(in project: String) throws(ApprovedCommandsError) -> [ApprovedCommand] {
        try all().filter { $0.project == project }
    }

    public func forget(_ entry: ApprovedCommand) throws(ApprovedCommandsError) {
        try write(try all().filter { !$0.isSame(as: entry) })
    }

    public func forgetAll(in project: String) throws(ApprovedCommandsError) {
        try write(try all().filter { $0.project != project })
    }

    private func all() throws(ApprovedCommandsError) -> [ApprovedCommand] {
        if let cached { return cached }
        let loaded = try store.all()
        cached = loaded
        return loaded
    }

    private func write(_ commands: [ApprovedCommand]) throws(ApprovedCommandsError) {
        try store.replace(with: commands)
        cached = commands
    }

    private func entry(_ command: String, subject: ApprovalSubject, project: String)
        throws(ApprovedCommandsError) -> ApprovedCommand
    {
        ApprovedCommand(
            project: project, rule: subject.headline?.ruleKey ?? "", environment: subject.environment.kind,
            digest: try digest.digest(command), display: subject.command)
    }
}
