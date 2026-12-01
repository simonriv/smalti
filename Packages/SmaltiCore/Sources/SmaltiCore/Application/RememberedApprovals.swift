/// «Aprobar siempre en este proyecto» (spec F7.5 A1): a command matches when its project, rule, environment and
/// exact text are the ones approved. A store that cannot be read remembers nothing, so the card asks again.
@MainActor
public final class RememberedApprovals {
    private let store: any ApprovedCommands
    private let digest: any CommandDigest

    public init(store: any ApprovedCommands, digest: any CommandDigest) {
        self.store = store
        self.digest = digest
    }

    public func matches(_ command: String, subject: ApprovalSubject, project: String) -> Bool {
        let key = entry(command, subject: subject, project: project)
        return stored().contains { $0.isSame(as: key) }
    }

    public func remember(_ command: String, subject: ApprovalSubject, project: String)
        throws(ApprovedCommandsError)
    {
        let key = entry(command, subject: subject, project: project)
        let current = try store.all()
        guard !current.contains(where: { $0.isSame(as: key) }) else { return }
        try store.replace(with: current + [key])
    }

    public func entries(in project: String) -> [ApprovedCommand] {
        stored().filter { $0.project == project }
    }

    public func forget(_ entry: ApprovedCommand) throws(ApprovedCommandsError) {
        try store.replace(with: try store.all().filter { !$0.isSame(as: entry) })
    }

    public func forgetAll(in project: String) throws(ApprovedCommandsError) {
        try store.replace(with: try store.all().filter { $0.project != project })
    }

    private func stored() -> [ApprovedCommand] {
        (try? store.all()) ?? []
    }

    private func entry(_ command: String, subject: ApprovalSubject, project: String) -> ApprovedCommand {
        ApprovedCommand(
            project: project, rule: subject.headline?.rule ?? "", environment: subject.environment.kind,
            digest: digest.digest(command), display: subject.command)
    }
}
