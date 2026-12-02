import Foundation
import SmaltiCore
import SmaltiIPCProtocol
import Synchronization

/// How the socket answers `vault` requests: who is trusted and how long a request waits for the app.
public struct VaultSocket: Sendable {
    /// Until the app calls `acceptVault(_:)`, every caller is refused.
    public static let closed = VaultSocket(verifier: RefuseEveryCaller(), waitSeconds: 0)
    /// Touch ID included: past this the CLI hears `unreachable` (69).
    public static let standardWaitSeconds = 120

    public let verifier: any CallerVerifier
    public let waitSeconds: Int

    public init(verifier: any CallerVerifier, waitSeconds: Int = standardWaitSeconds) {
        self.verifier = verifier
        self.waitSeconds = waitSeconds
    }
}

/// The current `VaultSocket`, shared by the app (which sets it) and the connections (which read it).
final class VaultGate: Sendable {
    private let socket = Mutex(VaultSocket.closed)

    var current: VaultSocket {
        get { socket.withLock { $0 } }
        set { socket.withLock { $0 = newValue } }
    }
}

struct RefuseEveryCaller: CallerVerifier {
    func isTrusted(_ client: Int32) -> Bool { false }
}

/// What `smalti run` asked for, as the socket read it. The app adds the project and whether the pane has an agent.
public struct VaultCallInfo: Sendable {
    public let pane: PaneID?
    public let directory: String
    public let references: [String: SecretReference]
    public let program: String
    public let arguments: [String]
}

/// A trusted request waiting for the app. `reply` answers once; a late or second answer is ignored.
public struct VaultCall: Sendable {
    public let id: UUID
    public let info: VaultCallInfo
    public let reply: @Sendable (Result<[String: [UInt8]], VaultError>) -> Void
}

/// Every `VaultCall` ends exactly once, when its connection closes: with the child's end, or `nil` when the CLI
/// closed without saying how the child ended.
public struct VaultCallEnd: Sendable, Equatable {
    public let id: UUID
    public let end: VaultRunEnd?
}

/// One vault connection waiting for the app's answer.
final class VaultWaiter: Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    private let answer = Mutex<VaultWire.Response?>(nil)

    func resolve(_ value: VaultWire.Response) {
        let isFirst = answer.withLock { current in
            guard current == nil else { return false }
            current = value
            return true
        }
        if isFirst { semaphore.signal() }
    }

    func wait(seconds: Int, isGone: () -> Bool) -> VaultWire.Response? {
        let deadline = DispatchTime.now() + .seconds(seconds)
        while DispatchTime.now() < deadline {
            if semaphore.wait(timeout: min(deadline, .now() + .milliseconds(250))) == .success { break }
            if isGone() { break }
        }
        return answer.withLock { $0 }
    }
}

/// The vault connections waiting now, bounded, so stopping can answer them.
final class VaultWaiters: Sendable {
    static let maximum = 40
    private let waiting = Mutex<[UUID: VaultWaiter]>([:])
    private let closed = Mutex(false)

    func add(_ id: UUID) -> VaultWaiter? {
        waiting.withLock { all in
            guard !closed.withLock({ $0 }), all.count < Self.maximum else { return nil }
            let waiter = VaultWaiter()
            all[id] = waiter
            return waiter
        }
    }

    func remove(_ id: UUID) {
        _ = waiting.withLock { $0.removeValue(forKey: id) }
    }

    func close() {
        closed.withLock { $0 = true }
        for waiter in waiting.withLock({ Array($0.values) }) {
            waiter.resolve(VaultWire.Response(error: VaultWire.ErrorCode.unreachable))
        }
    }
}

/// Turns a vault request into a call for the app and its answer, off the main actor.
struct VaultDelivery: Sendable {
    let calls: AsyncStream<VaultCall>.Continuation
    let ends: AsyncStream<VaultCallEnd>.Continuation
    let refusals: AsyncStream<VaultCallInfo>.Continuation
    let waiters: VaultWaiters
    let gate: VaultGate

    func answer(_ request: IPCRequest, client: Int32, isGone: () -> Bool) -> SocketAnswer {
        guard let info = try? Self.info(of: request) else { return .line(error: VaultWire.ErrorCode.malformed) }
        let current = gate.current
        guard current.verifier.isTrusted(client) else {
            refusals.yield(info)
            return .line(error: VaultWire.ErrorCode.untrustedCaller)
        }
        let id = UUID()
        guard let waiter = waiters.add(id) else { return .line(error: VaultWire.ErrorCode.unreachable) }
        defer { waiters.remove(id) }
        let call = VaultCall(id: id, info: info) { result in
            switch result {
            case .success(let values): waiter.resolve(VaultWire.Response(values: values))
            case .failure(let error):
                waiter.resolve(
                    VaultWire.Response(error: ResolveSecrets.code(of: error), detail: Self.detail(of: error)))
            }
        }
        if case .terminated = calls.yield(call) {
            waiter.resolve(VaultWire.Response(error: VaultWire.ErrorCode.unreachable))
        }
        let response =
            waiter.wait(seconds: current.waitSeconds, isGone: isGone)
            ?? VaultWire.Response(error: VaultWire.ErrorCode.unreachable)
        let ends = self.ends
        return SocketAnswer(line: (try? VaultWire.line(response)) ?? Data()) { last in
            let end = last.flatMap { try? VaultWire.decode(VaultWire.End.self, from: $0) }
            ends.yield(
                VaultCallEnd(
                    id: id,
                    end: end.map {
                        VaultRunEnd(exitStatus: $0.exitStatus, signal: $0.signal, replacements: $0.replacements)
                    }
                ))
        }
    }

    private static func detail(of error: VaultError) -> [String]? {
        switch error {
        case .missing(let references): references.map(\.text)
        case .conflict(let variables), .valuesStillInFile(let variables): variables
        case .unreadable(let operation, let cause): [operation, cause]
        default: nil
        }
    }

    private static func info(of request: IPCRequest) throws -> VaultCallInfo {
        let wire = try VaultWire.request(from: request)
        var references: [String: SecretReference] = [:]
        for (name, text) in wire.references {
            guard let reference = SecretReference(parsing: text) else {
                throw IPCCodecError.malformed(reason: "not a reference: \(name)")
            }
            references[name] = reference
        }
        guard !references.isEmpty else { throw IPCCodecError.malformed(reason: "no references") }
        return VaultCallInfo(
            pane: UUID(uuidString: wire.pane).map(PaneID.init(rawValue:)), directory: wire.directory,
            references: references, program: wire.program, arguments: wire.arguments)
    }
}

/// What a connection writes back, and, for a vault call, what to do with the line the CLI sends last (`nil` when it
/// closed without one).
struct SocketAnswer: Sendable {
    let line: Data
    let afterward: (@Sendable (Data?) -> Void)?

    init(line: Data, afterward: (@Sendable (Data?) -> Void)? = nil) {
        self.line = line
        self.afterward = afterward
    }

    static func line(error code: String) -> SocketAnswer {
        SocketAnswer(line: (try? VaultWire.line(VaultWire.Response(error: code))) ?? Data())
    }

    static func ipc(_ response: IPCResponse) -> SocketAnswer {
        SocketAnswer(line: (try? IPCCodec.encode(response)) ?? Data())
    }
}
