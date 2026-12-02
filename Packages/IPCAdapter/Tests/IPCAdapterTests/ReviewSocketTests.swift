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

    private func send(_ hook: String, id: String, pane: String = "") async -> IPCResponse? {
        let path = self.path
        let line = (try? IPCCodec.encode(IPCRequest(review: hook, id: id, pane: pane))) ?? Data()
        let data = await Task.detached { SocketClient.send(line, to: path) }.value
        return data.flatMap { try? IPCCodec.decodeResponse($0) }
    }

    @Test func actionReachesTheApp() async throws {
        let server = try UnixSocketTelemetry(socketFile: socketFile, clock: { Date() }, texts: .spanish)
        defer { server.stop() }
        var actions = server.reviewActions().makeAsyncIterator()
        let id = UUID()

        let pane = PaneID()
        let answer = await send("approve", id: id.uuidString, pane: pane.description)
        let action = await actions.next()

        #expect(answer == IPCResponse(ok: true, error: nil))
        #expect(action == ReviewActionRequest(id: id, action: .approve, pane: pane))
    }

    @Test func missingPaneIsKeptAsNone() async throws {
        let server = try UnixSocketTelemetry(socketFile: socketFile, clock: { Date() }, texts: .spanish)
        defer { server.stop() }
        var actions = server.reviewActions().makeAsyncIterator()
        let id = UUID()

        _ = await send("submit", id: id.uuidString)

        #expect(await actions.next() == ReviewActionRequest(id: id, action: .submit, pane: nil))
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
