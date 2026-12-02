import Foundation
import SmaltiIPCProtocol

/// `smalti review <submit|approve|close> --id <uuid>` (spec F10): Neovim's review script tells the app what the
/// user decided. Exits 0 when the app received it (it checks the pane and the review afterwards; a decision it
/// ignores leaves the review open, and its pane closing counts as «closed»), 1 when it refused the request or could
/// not be reached, 64 on bad arguments.
enum ReviewCommand {
    static let actions: Set<String> = ["submit", "approve", "close"]
    static let answerTimeout: Duration = .seconds(2)

    static func run(_ invocation: Invocation, transport: any GuardTransport) -> Int32 {
        let arguments = invocation.arguments
        guard arguments.count == 4, actions.contains(arguments[1]), arguments[2] == "--id",
            UUID(uuidString: arguments[3]) != nil
        else {
            // strings-catalog: keep
            FileHandle.standardError.write(Data("usage: smalti review <submit|approve|close> --id <uuid>\n".utf8))
            return EventCommand.usageError
        }
        guard let socket = invocation.environment["SMALTI_SOCKET"], !socket.isEmpty,
            let line = try? IPCCodec.encode(
                IPCRequest(review: arguments[1], id: arguments[3], pane: invocation.environment["SMALTI_PANE_ID"] ?? "")
            ),
            let answer = try? transport.exchange(
                line, to: socket, connectTimeout: EventCommand.connectTimeout, answerTimeout: answerTimeout),
            let response = try? IPCCodec.decodeResponse(answer.prefix { $0 != UInt8(ascii: "\n") })
        else { return 1 }
        return response.ok ? 0 : 1
    }
}
