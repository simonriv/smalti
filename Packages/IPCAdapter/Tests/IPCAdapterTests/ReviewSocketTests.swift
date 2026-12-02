import Foundation
import IPCAdapter
import SmaltiCore
import SmaltiIPCProtocol
import Testing

/// Spec F10: review requests reach the app as `ReviewActionRequest`s.
@MainActor
@Suite("Review requests on the socket", .serialized)
struct ReviewSocketTests {
    private let directory = URL(filePath: "/tmp").appending(path: "smalti-rev-\(UUID().uuidString.prefix(8))")
    private var socketFile: URL { directory.appending(path: "smalti.sock") }
    private var path: String { socketFile.path(percentEncoded: false) }

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func send(_ hook: String, id: String) async -> IPCResponse? {
        let path = self.path
        let line = (try? IPCCodec.encode(IPCRequest(review: hook, id: id))) ?? Data()
        let data = await Task.detached { SocketClient.send(line, to: path) }.value
        return data.flatMap { try? IPCCodec.decodeResponse($0) }
    }

    @Test func actionReachesTheApp() async throws {
        let server = try UnixSocketTelemetry(socketFile: socketFile, clock: { Date() }, texts: .spanish)
        defer { server.stop() }
        var actions = server.reviewActions().makeAsyncIterator()
        let id = UUID()

        let answer = await send("approve", id: id.uuidString)
        let action = await actions.next()

        #expect(answer == IPCResponse(ok: true, error: nil))
        #expect(action == ReviewActionRequest(id: id, action: .approve))
    }

    @Test func unknownActionIsRefused() async throws {
        let server = try UnixSocketTelemetry(socketFile: socketFile, clock: { Date() }, texts: .spanish)
        defer { server.stop() }

        #expect(await send("merge", id: UUID().uuidString)?.ok == false)
    }

    @Test func badIdIsRefused() async throws {
        let server = try UnixSocketTelemetry(socketFile: socketFile, clock: { Date() }, texts: .spanish)
        defer { server.stop() }

        #expect(await send("submit", id: "x")?.ok == false)
    }
}
