import Darwin
import Foundation
import SmaltiCore
import SmaltiIPCProtocol
import Synchronization

/// `TelemetrySource` over a Unix socket (`<state>/smalti.sock`, 0600): one JSON request per connection from the
/// `smalti` CLI, answered with `{"ok":…}`. A bad request is refused without stopping the server. A socket file left
/// by a crashed instance is replaced; one a live instance answers on is never touched (`socketInUse`). Two instances
/// of the same build starting in the same instant could both see the file as stale; that window is accepted.
///
/// F7.5: a `guard` request also reports its `PreToolUse` event, then becomes a `GuardRequest` and keeps its
/// connection open until the app replies (at most `guardWaitSeconds`); stopping the server denies every open one.
///
/// F11: a `vault` request from a trusted caller (`acceptVault(_:)`) becomes a `VaultCall`; its connection stays open
/// while the child runs and ends in one `VaultCallEnd`. An untrusted caller is refused without a call.
@MainActor
public final class UnixSocketTelemetry: TelemetrySource, GuardRequests, ReviewActions {
    /// How long a guard connection waits for the app's decision before it is denied.
    public nonisolated static let guardWaitSeconds = 620
    /// Guard connections allowed to wait at once; the next one is denied.
    public nonisolated static let maximumWaitingGuards = 40

    private let path: String
    private let listener: SocketListener
    private let stream = AsyncStream<AgentEvent>.makeStream()
    private let guards = AsyncStream<GuardRequest>.makeStream()
    private let cancelled = AsyncStream<UUID>.makeStream()
    private let reviews = AsyncStream<ReviewActionRequest>.makeStream()
    private let waiters = GuardWaiters()
    private let vaultCallStream = AsyncStream<VaultCall>.makeStream()
    private let vaultEndStream = AsyncStream<VaultCallEnd>.makeStream()
    private let vaultRefusalStream = AsyncStream<VaultCallInfo>.makeStream()
    private let vaultWaiters = VaultWaiters()
    private let vaultGate = VaultGate()
    private let texts: GuardTexts

    /// `texts` words the denials the server answers itself (app closing, too many waiting, cancelled).
    public init(socketFile: URL, clock: @escaping @Sendable () -> Date, texts: GuardTexts) throws(IPCError) {
        path = socketFile.path(percentEncoded: false)
        self.texts = texts
        let delivery = Delivery(
            events: stream.continuation, guards: guards.continuation, cancelled: cancelled.continuation,
            reviews: reviews.continuation, waiters: waiters, clock: clock, texts: texts,
            vault: VaultDelivery(
                calls: vaultCallStream.continuation, ends: vaultEndStream.continuation,
                refusals: vaultRefusalStream.continuation, waiters: vaultWaiters, gate: vaultGate))
        listener = try SocketListener(path: path) { line, client in delivery.answer(line, client: client) }
    }

    public func events() -> AsyncStream<AgentEvent> { stream.stream }

    public func requests() -> AsyncStream<GuardRequest> { guards.stream }

    public func cancellations() -> AsyncStream<UUID> { cancelled.stream }

    public func reviewActions() -> AsyncStream<ReviewActionRequest> { reviews.stream }

    /// From now on `vault` requests from callers `socket.verifier` trusts reach `vaultCalls()`.
    public func acceptVault(_ socket: VaultSocket) {
        vaultGate.current = socket
    }

    public func vaultCalls() -> AsyncStream<VaultCall> { vaultCallStream.stream }

    public func vaultEnds() -> AsyncStream<VaultCallEnd> { vaultEndStream.stream }

    /// Requests refused because the caller is not the bundle's `smalti`, for the audit.
    public func vaultRefusals() -> AsyncStream<VaultCallInfo> { vaultRefusalStream.stream }

    /// Stops listening, denies the guard connections still waiting and removes the socket file.
    public func stop() {
        listener.stop()
        waiters.close(texts.unreachable)
        vaultWaiters.close()
        vaultCallStream.continuation.finish()
        vaultRefusalStream.continuation.finish()
        stream.continuation.finish()
        guards.continuation.finish()
        cancelled.continuation.finish()
        reviews.continuation.finish()
    }
}

/// What a connection does with its request, off the main actor.
private struct Delivery: Sendable {
    let events: AsyncStream<AgentEvent>.Continuation
    let guards: AsyncStream<GuardRequest>.Continuation
    let cancelled: AsyncStream<UUID>.Continuation
    let reviews: AsyncStream<ReviewActionRequest>.Continuation
    let waiters: GuardWaiters
    let clock: @Sendable () -> Date
    let texts: GuardTexts
    let vault: VaultDelivery

    func answer(_ line: Data, client: Int32) -> SocketAnswer {
        do {
            let request = try IPCCodec.decodeRequest(line)
            guard request.version == IPCLimits.version else { return .ipc(unsupported(request)) }
            switch request.kind {
            case IPCRequest.eventKind:
                events.yield(try HookPayloadTranslator.event(request, at: clock()))
                return .ipc(IPCResponse(ok: true, error: nil))
            case IPCRequest.guardKind:
                return .ipc(try decide(request, client: client))
            case IPCRequest.reviewKind:
                return .ipc(review(request))
            case IPCRequest.vaultKind:
                return vault.answer(request, client: client) { Self.hasHungUp(client) }
            default:
                return .ipc(unsupported(request))
            }
        } catch {
            return .ipc(IPCResponse(ok: false, error: String(describing: error)))
        }
    }

    /// F10: a decision from Neovim's review script; the app answers it on its own time.
    private func review(_ request: IPCRequest) -> IPCResponse {
        let payload = (try? JSONSerialization.jsonObject(with: request.payload)) as? [String: Any]
        guard let action = ReviewAction(rawValue: request.hook),
            let id = (payload?["id"] as? String).flatMap(UUID.init(uuidString:))
        else { return IPCResponse(ok: false, error: "bad review request \(request.hook)") }
        let pane = UUID(uuidString: request.pane).map(PaneID.init(rawValue:))
        reviews.yield(ReviewActionRequest(id: id, action: action, pane: pane))
        return IPCResponse(ok: true, error: nil)
    }

    private func unsupported(_ request: IPCRequest) -> IPCResponse {
        IPCResponse(ok: false, error: "unsupported request v\(request.version) \(request.kind)")
    }

    /// Reports the event, hands the request to the app and blocks this connection's thread until it replies.
    private func decide(_ request: IPCRequest, client: Int32) throws(IPCError) -> IPCResponse {
        let now = clock()
        events.yield(try HookPayloadTranslator.guardEvent(request, at: now))
        guard let waiter = waiters.add() else {
            return response(.deny(waiters.isClosed ? texts.unreachable : texts.tooManyPending))
        }
        defer { waiters.remove(waiter) }
        let guarded = try HookPayloadTranslator.guardRequest(request, at: now) { waiter.resolve($0) }
        // Review 1: a server stopping right now finished the stream; nobody would ever answer.
        if case .terminated = guards.yield(guarded) { waiter.resolve(.deny(texts.unreachable)) }
        let decision = waiter.wait(seconds: UnixSocketTelemetry.guardWaitSeconds) { Self.hasHungUp(client) }
        if decision == nil, Self.hasHungUp(client) {
            // Final review (I2): the hook was cancelled; the app withdraws the request and its card.
            cancelled.yield(guarded.id)
            return response(.deny(texts.cancelled))
        }
        return response(decision ?? .deny(texts.unreachable))
    }

    /// The CLI never half-closes: end of stream on its connection means it is gone (Claude cancelled the hook).
    private static func hasHungUp(_ client: Int32) -> Bool {
        var byte: UInt8 = 0
        let count = recv(client, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
        return count == 0 || (count < 0 && errno != EAGAIN && errno != EWOULDBLOCK)
    }

    private func response(_ decision: GuardDecision) -> IPCResponse {
        switch decision {
        case .allow: IPCResponse(ok: true, error: nil, decision: .allow, reason: nil)
        case .deny(let reason): IPCResponse(ok: true, error: nil, decision: .deny, reason: reason)
        case .delegate(let reason): IPCResponse(ok: true, error: nil, decision: .ask, reason: reason)
        }
    }
}

/// One guard connection waiting for its decision; the first decision wins.
final class GuardWaiter: Sendable {
    let id = UUID()
    private let semaphore = DispatchSemaphore(value: 0)
    private let decision = Mutex<GuardDecision?>(nil)

    func resolve(_ value: GuardDecision) {
        let isFirst = decision.withLock { current in
            guard current == nil else { return false }
            current = value
            return true
        }
        if isFirst { semaphore.signal() }
    }

    /// Waits for the decision in short slices, giving up early when `isGone` says the asker left.
    func wait(seconds: Int, isGone: () -> Bool = { false }) -> GuardDecision? {
        let deadline = DispatchTime.now() + .seconds(seconds)
        while DispatchTime.now() < deadline {
            if semaphore.wait(timeout: min(deadline, .now() + .milliseconds(250))) == .success { break }
            if isGone() { break }
        }
        return decision.withLock { $0 }
    }
}

/// The guard connections waiting now, so stopping can deny them and their number stays bounded.
final class GuardWaiters: Sendable {
    private let waiting = Mutex<[UUID: GuardWaiter]>([:])
    private let closed = Mutex(false)

    var isClosed: Bool { closed.withLock { $0 } }

    /// A new waiter; nil when the server stopped or too many already wait.
    func add() -> GuardWaiter? {
        waiting.withLock { all in
            guard !isClosed, all.count < UnixSocketTelemetry.maximumWaitingGuards else { return nil }
            let waiter = GuardWaiter()
            all[waiter.id] = waiter
            return waiter
        }
    }

    func remove(_ waiter: GuardWaiter) {
        _ = waiting.withLock { $0.removeValue(forKey: waiter.id) }
    }

    /// From now on no guard waits: those waiting are denied, and new ones are refused.
    func close(_ reason: String) {
        closed.withLock { $0 = true }
        denyAll(reason)
    }

    func denyAll(_ reason: String) {
        let all = waiting.withLock { Array($0.values) }
        for waiter in all { waiter.resolve(.deny(reason)) }
    }
}

/// The socket itself: accepts on a background queue and serves each connection there.
private final class SocketListener: @unchecked Sendable {
    /// A client that sends nothing for this long is dropped.
    private static let readTimeoutSeconds = 1
    private let fd: Int32
    private let path: String
    private let source: DispatchSourceRead
    private let queue = DispatchQueue(label: "dev.simonriv.smalti.ipc")
    /// Each connection is served on its own, so a client that says nothing cannot hold up the others.
    private let connections = DispatchQueue(label: "dev.simonriv.smalti.ipc.connections", attributes: .concurrent)
    private let stopped = Mutex(false)

    init(path: String, handle: @escaping @Sendable (Data, Int32) -> SocketAnswer) throws(IPCError) {
        try UnixSocketFile.checkLength(path)
        try UnixSocketFile.claim(path)
        self.path = path
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw .socketFailed(operation: "socket", path: path, code: errno) }
        // Accepted connections inherit it: a client that hangs up never raises SIGPIPE in the app.
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        do {
            try UnixSocketFile.bind(fd, to: path)
        } catch {
            close(fd)
            unlink(path)
            throw error
        }
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        let listening = fd
        let connections = self.connections
        source.setEventHandler {
            let client = accept(listening, nil, nil)
            connections.async { Self.serve(client, handle: handle) }
        }
        source.setCancelHandler { close(listening) }
        source.resume()
    }

    deinit {
        stop()
    }

    /// Stops listening and removes the socket file, once.
    func stop() {
        let wasStopped = stopped.withLock { done in
            defer { done = true }
            return done
        }
        guard !wasStopped else { return }
        source.cancel()
        unlink(path)
    }

    private static func serve(_ client: Int32, handle: (Data, Int32) -> SocketAnswer) {
        guard client >= 0 else { return }
        defer { close(client) }
        // A client that hangs up early (a probe, a killed CLI) must not take the app down with SIGPIPE.
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: readTimeoutSeconds, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let answer =
            readLine(client).map { handle($0, client) }
            ?? .ipc(IPCResponse(ok: false, error: "message over \(IPCLimits.maxMessageBytes) bytes"))
        _ = answer.line.withUnsafeBytes { write(client, $0.baseAddress, answer.line.count) }
        guard let afterward = answer.afterward else { return }
        // F11: the child may run for hours; the CLI's last line (or its hang-up) ends the call.
        var forever = timeval(tv_sec: 0, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &forever, socklen_t(MemoryLayout<timeval>.size))
        let last = readLine(client)
        afterward(last?.isEmpty == false ? last : nil)
    }

    /// The request up to its newline or the end of the stream; nil when it exceeds the limit.
    private static func readLine(_ client: Int32) -> Data? {
        var line = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(client, &buffer, buffer.count)
            guard count > 0 else { return line }
            line.append(contentsOf: buffer.prefix(count))
            if line.count > IPCLimits.maxMessageBytes + 1 { return nil }
            if let end = line.firstIndex(of: UInt8(ascii: "\n")) { return line.prefix(upTo: end) }
        }
    }
}
