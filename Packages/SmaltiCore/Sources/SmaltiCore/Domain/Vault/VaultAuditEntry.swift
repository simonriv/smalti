import Foundation

/// How a `smalti run` ended: its status or the signal that killed it, and how many values the filter replaced.
public struct VaultRunEnd: Equatable, Codable, Sendable {
    public let exitStatus: Int32?
    public let signal: Int32?
    public let replacements: Int

    public init(exitStatus: Int32?, signal: Int32?, replacements: Int) {
        self.exitStatus = exitStatus
        self.signal = signal
        self.replacements = replacements
    }
}

/// One line of the vault's audit (spec F11): which process, from which pane and with or without an agent, used
/// which references. Never a value; the arguments go through `CommandRedaction` and the vault's own values.
public struct VaultAuditEntry: Equatable, Codable, Sendable {
    public enum Outcome: Equatable, Codable, Sendable {
        case granted
        case denied(String)
    }

    public let id: UUID
    public let date: Date
    public let project: ProjectKey
    public let references: [String]
    public let pane: String?
    public let program: String
    public let arguments: String
    public let hasAgent: Bool
    public let outcome: Outcome
    public var end: VaultRunEnd?

    public init(
        id: UUID, date: Date, project: ProjectKey, references: [String], pane: String?, program: String,
        arguments: String, hasAgent: Bool, outcome: Outcome, end: VaultRunEnd? = nil
    ) {
        self.id = id
        self.date = date
        self.project = project
        self.references = references
        self.pane = pane
        self.program = program
        self.arguments = arguments
        self.hasAgent = hasAgent
        self.outcome = outcome
        self.end = end
    }
}
