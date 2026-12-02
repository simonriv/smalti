import Foundation
import SmaltiIPCProtocol
import Testing

@testable import smalti

/// Spec F10: `smalti review <submit|approve|close> --id <id>`, called by Neovim's review script.
@Suite("smalti review")
struct ReviewCommandTests {
    private static let id = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
    private static let pane = "8D8AC610-566D-4EF0-9C22-186B2A5ED793"
    private static let environment = ["SMALTI_SOCKET": "/tmp/s.sock", "SMALTI_PANE_ID": pane]

    private func run(
        _ arguments: [String], _ transport: FakeGuardTransport, environment: [String: String] = environment
    )
        -> Int32
    {
        EventCommand.run(
            Invocation(arguments: arguments, environment: environment, input: { Data() }),
            transport: SocketTransport(), guardTransport: transport)
    }

    @Test func sendsTheReviewRequest() throws {
        let transport = FakeGuardTransport(.response(IPCResponse(ok: true, error: nil)))

        _ = run(["review", "submit", "--id", Self.id], transport)

        let line = try #require(transport.sent.first)
        let request = try IPCCodec.decodeRequest(line.dropLast())
        #expect(request.kind == "review")
        #expect(request.hook == "submit")
        #expect(transport.payload["id"] as? String == Self.id)
        #expect(request.pane == Self.pane)
    }

    @Test func okExitsZero() {
        let transport = FakeGuardTransport(.response(IPCResponse(ok: true, error: nil)))

        #expect(run(["review", "approve", "--id", Self.id], transport) == 0)
    }

    @Test func refusalExitsOne() {
        let transport = FakeGuardTransport(.response(IPCResponse(ok: false, error: "no review")))

        #expect(run(["review", "close", "--id", Self.id], transport) == 1)
    }

    @Test func unreachableAppExitsOne() {
        #expect(run(["review", "submit", "--id", Self.id], FakeGuardTransport(.unreachable)) == 1)
    }

    @Test func noSocketExitsOne() {
        let transport = FakeGuardTransport(.response(IPCResponse(ok: true, error: nil)))

        #expect(run(["review", "submit", "--id", Self.id], transport, environment: [:]) == 1)
        #expect(transport.sent.isEmpty)
    }

    @Test(arguments: [
        ["review"], ["review", "merge", "--id", id], ["review", "submit", "--id", "not-a-uuid"],
        ["review", "submit", id], ["review", "submit", "--id", id, "extra"],
    ])
    func badArgumentsAreAUsageError(_ arguments: [String]) {
        let transport = FakeGuardTransport(.response(IPCResponse(ok: true, error: nil)))

        #expect(run(arguments, transport) == 64)
        #expect(transport.sent.isEmpty)
    }
}
