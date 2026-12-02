import Foundation

/// F11: the `vault` conversation between `smalti run` and the app, on one connection that lives as long as the child.
///
/// 1. The CLI sends an `IPCRequest` of kind `vault` whose payload is a `Request`.
/// 2. The app answers one `Response` line: the values (base64) or an error code.
/// 3. When the child ends, the CLI sends one `End` line and closes. Closing without it means the CLI vanished.
///
/// Nothing here describes or logs a value: `Response` prints only the names it carries.
public enum VaultWire {
    public struct Request: Codable, Equatable, Sendable {
        public let pane: String
        public let directory: String
        /// Variable name → reference text (`smalti://<entorno>/<NOMBRE>`).
        public let references: [String: String]
        public let program: String
        public let arguments: [String]

        public init(pane: String, directory: String, references: [String: String], program: String, arguments: [String])
        {
            self.pane = pane
            self.directory = directory
            self.references = references
            self.program = program
            self.arguments = arguments
        }
    }

    public struct Response: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        /// Variable name → value in base64.
        public let values: [String: String]?
        public let error: String?
        /// What the error is about: the missing references, the clashing variables or the cause. Never a value.
        public let detail: [String]?

        public init(values: [String: [UInt8]]) {
            self.values = values.mapValues { Data($0).base64EncodedString() }
            error = nil
            detail = nil
        }

        public init(error: String, detail: [String]? = nil) {
            values = nil
            self.error = error
            self.detail = detail
        }

        public func decodedValues() -> [String: [UInt8]]? {
            guard let values else { return nil }
            var decoded: [String: [UInt8]] = [:]
            for (name, text) in values {
                guard let data = Data(base64Encoded: text) else { return nil }
                decoded[name] = Array(data)
            }
            return decoded
        }

        public var description: String {
            if let error { return "VaultWire.Response(error: \(error), detail: \(detail ?? []))" }
            return "VaultWire.Response(values for: \((values ?? [:]).keys.sorted()))"
        }

        public var debugDescription: String { description }
    }

    /// How the child ended: its exit status or the signal that killed it, and how many secrets the filter replaced.
    public struct End: Codable, Equatable, Sendable {
        public let exitStatus: Int32?
        public let signal: Int32?
        public let replacements: Int

        public init(exitStatus: Int32?, signal: Int32?, replacements: Int) {
            self.exitStatus = exitStatus
            self.signal = signal
            self.replacements = replacements
        }
    }

    /// Error codes the server answers by itself; the rest are the domain's (`ResolveSecrets`).
    public enum ErrorCode {
        /// The app did not answer in time or is closing.
        public static let unreachable = "unreachable"
        public static let malformed = "malformed"
        public static let untrustedCaller = "untrustedCaller"
        public static let disabled = "disabled"
    }

    /// `smalti run`'s exit for an error code: 78 (`EX_CONFIG`) for what the user's files or vault must fix, 77
    /// (`EX_NOPERM`) for a refusal, 69 (`EX_UNAVAILABLE`) for everything else.
    public static func exitStatus(forError code: String) -> Int32 {
        switch code {
        case "missing", "conflict": 78
        case "cancelled", "screenLocked", ErrorCode.untrustedCaller: 77
        default: 69
        }
    }

    public static func ipcRequest(_ request: Request) throws(IPCCodecError) -> IPCRequest {
        let payload: Data
        do { payload = try JSONEncoder().encode(request) } catch {
            throw .malformed(reason: String(describing: error))
        }
        return IPCRequest(
            version: IPCLimits.version, kind: IPCRequest.vaultKind, pane: request.pane, hook: "run", payload: payload)
    }

    public static func request(from ipc: IPCRequest) throws(IPCCodecError) -> Request {
        try decode(Request.self, from: ipc.payload)
    }

    /// One JSON line ending in `\n`.
    public static func line(_ value: some Encodable) throws(IPCCodecError) -> Data {
        do { return try JSONEncoder().encode(value) + Data([UInt8(ascii: "\n")]) } catch {
            throw .malformed(reason: String(describing: error))
        }
    }

    public static func decode<Value: Decodable>(_ type: Value.Type, from line: Data) throws(IPCCodecError) -> Value {
        guard line.count <= IPCLimits.maxMessageBytes else { throw .tooLarge(bytes: line.count) }
        do { return try JSONDecoder().decode(type, from: line) } catch {
            throw .malformed(reason: "not a vault \(type)")
        }
    }
}
