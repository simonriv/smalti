import Darwin
import Foundation
import IPCAdapter
import SmaltiCore
import SmaltiIPCProtocol
import Synchronization
import Testing

/// Spec F11: `kind: "vault"` over the socket. The connection stays open while the child runs and ends with its exit.
@MainActor
@Suite("Vault requests", .serialized)
struct VaultRequestTests {
    private struct FixedVerifier: CallerVerifier {
        let answer: Bool
        func isTrusted(_ client: Int32) -> Bool { answer }
    }

    private let directory = URL(filePath: "/tmp").appending(path: "smalti-vr-\(UUID().uuidString.prefix(8))")
    private var path: String { directory.appending(path: "smalti.sock").path(percentEncoded: false) }
    private let pane = PaneID()

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func server(trusted: Bool = true, waitSeconds: Int = 5) throws -> UnixSocketTelemetry {
        let server = try UnixSocketTelemetry(socketFile: URL(filePath: path), clock: { Date() }, texts: .spanish)
        server.acceptVault(VaultSocket(verifier: FixedVerifier(answer: trusted), waitSeconds: waitSeconds))
        return server
    }

    private func line(_ references: [String: String] = ["DB": "smalti://prod/DB"]) throws -> Data {
        let request = VaultWire.Request(
            pane: pane.description, directory: "/r/app", references: references, program: "npm", arguments: ["test"])
        return try IPCCodec.encode(try VaultWire.ipcRequest(request))
    }

    /// Opens a connection, sends the request and reads the one-line answer, leaving the connection open.
    private func open(_ request: Data) -> Task<(Int32, VaultWire.Response?), Never> {
        let path = self.path
        return Task.detached {
            guard let fd = SocketClient.openWriting(request, to: path) else { return (-1, nil) }
            return (fd, Self.readLine(fd).flatMap { try? VaultWire.decode(VaultWire.Response.self, from: $0) })
        }
    }

    private nonisolated static func readLine(_ fd: Int32) -> Data? {
        var line = Data()
        var byte: UInt8 = 0
        while read(fd, &byte, 1) == 1 {
            if byte == UInt8(ascii: "\n") { return line }
            line.append(byte)
        }
        return line.isEmpty ? nil : line
    }

    private func finish(_ fd: Int32, with end: VaultWire.End?) throws {
        if let end {
            let data = try VaultWire.line(end)
            _ = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) }
        }
        close(fd)
    }

    @Test func trustedRequestIsAnsweredWithItsValues() async throws {
        let telemetry = try server()
        defer { telemetry.stop() }
        var calls = telemetry.vaultCalls().makeAsyncIterator()

        let answer = open(try line())
        let call = try #require(await calls.next())
        #expect(call.info.references == ["DB": SecretReference(parsing: "smalti://prod/DB")!])
        #expect(call.info.directory == "/r/app")
        #expect(call.info.pane == pane)
        #expect(call.info.program == "npm")
        call.reply(.success(["DB": Array("postgres://x".utf8)]))
        let (fd, response) = await answer.value

        #expect(response?.decodedValues() == ["DB": Array("postgres://x".utf8)])
        try finish(fd, with: nil)
    }

    @Test func theEndLineReachesTheApp() async throws {
        let telemetry = try server()
        defer { telemetry.stop() }
        var calls = telemetry.vaultCalls().makeAsyncIterator()
        var ends = telemetry.vaultEnds().makeAsyncIterator()
        let answer = open(try line())
        let call = try #require(await calls.next())
        call.reply(.success(["DB": [1]]))
        let (fd, _) = await answer.value

        try finish(fd, with: VaultWire.End(exitStatus: 3, signal: nil, replacements: 2))

        let end = try #require(await ends.next())
        #expect(end.id == call.id)
        #expect(end.end == VaultRunEnd(exitStatus: 3, signal: nil, replacements: 2))
    }

    @Test func aVanishedCLIStillEnds() async throws {
        let telemetry = try server()
        defer { telemetry.stop() }
        var calls = telemetry.vaultCalls().makeAsyncIterator()
        var ends = telemetry.vaultEnds().makeAsyncIterator()
        let answer = open(try line())
        let call = try #require(await calls.next())
        call.reply(.success(["DB": [1]]))
        let (fd, _) = await answer.value

        try finish(fd, with: nil)

        let end = try #require(await ends.next())
        #expect(end.id == call.id)
        #expect(end.end == nil)
    }

    @Test func anErrorTravelsAsItsCode() async throws {
        let telemetry = try server()
        defer { telemetry.stop() }
        var calls = telemetry.vaultCalls().makeAsyncIterator()
        let answer = open(try line())
        let call = try #require(await calls.next())

        call.reply(.failure(.missing([SecretReference(parsing: "smalti://prod/DB")!])))

        let (fd, response) = await answer.value
        #expect(response?.error == "missing")
        #expect(response?.detail == ["smalti://prod/DB"])
        #expect(response?.values == nil)
        try finish(fd, with: nil)
    }

    @Test func untrustedCallerIsRefusedWithoutACall() async throws {
        let telemetry = try server(trusted: false)
        defer { telemetry.stop() }
        let seen = Mutex(0)
        let watcher = Task { for await _ in telemetry.vaultCalls() { seen.withLock { $0 += 1 } } }
        defer { watcher.cancel() }
        var refusals = telemetry.vaultRefusals().makeAsyncIterator()

        let (fd, response) = await open(try line()).value

        #expect(response?.error == "untrustedCaller")
        let refusal = try #require(await refusals.next())
        #expect(refusal.program == "npm")
        try await Task.sleep(for: .milliseconds(200))
        #expect(seen.withLock { $0 } == 0)
        try finish(fd, with: nil)
    }

    @Test func withoutAVerifierEveryCallerIsRefused() async throws {
        let telemetry = try UnixSocketTelemetry(socketFile: URL(filePath: path), clock: { Date() }, texts: .spanish)
        defer { telemetry.stop() }

        let (fd, response) = await open(try line()).value

        #expect(response?.error == "untrustedCaller")
        try finish(fd, with: nil)
    }

    @Test func malformedRequestIsRefused() async throws {
        let telemetry = try server()
        defer { telemetry.stop() }

        let (fd, response) = await open(try line(["DB": "not-a-reference"])).value

        #expect(response?.error == "malformed")
        try finish(fd, with: nil)
    }

    @Test func anAppThatDoesNotAnswerIsUnreachable() async throws {
        let telemetry = try server(waitSeconds: 1)
        defer { telemetry.stop() }
        var calls = telemetry.vaultCalls().makeAsyncIterator()
        let answer = open(try line())
        _ = try #require(await calls.next())

        let (fd, response) = await answer.value

        #expect(response?.error == "unreachable")
        #expect(VaultWire.exitStatus(forError: response?.error ?? "") == 69)
        try finish(fd, with: nil)
    }

    @Test func stoppingAnswersTheWaitingCallUnreachable() async throws {
        let telemetry = try server()
        var calls = telemetry.vaultCalls().makeAsyncIterator()
        let answer = open(try line())
        _ = try #require(await calls.next())

        telemetry.stop()

        let (fd, response) = await answer.value
        #expect(response?.error == "unreachable")
        try finish(fd, with: nil)
    }

    /// The values never reach a log: the code that carries them has no logger, print or os_log.
    @Test func vaultCodeNeverLogs() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Sources")
        let files = [
            "SmaltiIPCProtocol/VaultWire.swift", "IPCAdapter/CallerVerifier.swift",
            "IPCAdapter/UnixSocketTelemetry.swift", "IPCAdapter/VaultConnections.swift",
        ]
        for file in files {
            let text = try String(contentsOf: sources.appending(path: file), encoding: .utf8)
            for marker in ["Logger(", "os_log(", "print(", "NSLog("] {
                #expect(!text.contains(marker), "\(file) uses \(marker)")
            }
        }
    }
}
