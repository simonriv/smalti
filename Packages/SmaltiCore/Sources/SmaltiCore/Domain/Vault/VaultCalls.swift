import Foundation

/// Each `smalti run` call from asking to ending (review 2, I1). Touch ID can answer after the CLI left (⌃C, the
/// pane closed, its 120 s wait ran out): that grant is finished at once — audited without an end — and its values are
/// never kept.
public struct VaultCalls<Grant> {
    public enum Disposition: Equatable, Sendable {
        /// The call is still running: keep the grant until it ends.
        case keep
        /// The call already ended: audit it now and drop the values.
        case finishNow
    }

    private var asking: Set<UUID> = []
    private var running: [UUID: Grant] = [:]

    public init() {}

    public var isEmpty: Bool { asking.isEmpty && running.isEmpty }

    public mutating func asked(_ id: UUID) { asking.insert(id) }

    public mutating func granted(_ grant: Grant, to id: UUID) -> Disposition {
        guard asking.remove(id) != nil else { return .finishNow }
        running[id] = grant
        return .keep
    }

    public mutating func refused(_ id: UUID) { asking.remove(id) }

    /// The call's connection closed: its grant to finish, if it had one.
    public mutating func ended(_ id: UUID) -> Grant? {
        asking.remove(id)
        return running.removeValue(forKey: id)
    }
}
