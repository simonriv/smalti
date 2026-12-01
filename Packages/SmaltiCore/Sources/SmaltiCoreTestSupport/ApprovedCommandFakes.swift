import SmaltiCore

/// `ApprovedCommands` in memory; `failure` makes every read and write fail with it.
@MainActor
public final class InMemoryApprovedCommands: ApprovedCommands {
    public private(set) var stored: [ApprovedCommand]
    public var failure: ApprovedCommandsError?
    public private(set) var writes = 0
    public private(set) var reads = 0

    public init(_ stored: [ApprovedCommand] = []) {
        self.stored = stored
    }

    public func all() throws(ApprovedCommandsError) -> [ApprovedCommand] {
        reads += 1
        if let failure { throw failure }
        return stored
    }

    public func replace(with commands: [ApprovedCommand]) throws(ApprovedCommandsError) {
        if let failure { throw failure }
        stored = commands
        writes += 1
    }
}

/// `CommandDigest` that keeps the text visible (`d:<text>`), so tests can tell commands apart.
public struct FakeCommandDigest: CommandDigest {
    public init() {}

    public func digest(_ command: String) throws(ApprovedCommandsError) -> String { "d:" + command }
}
