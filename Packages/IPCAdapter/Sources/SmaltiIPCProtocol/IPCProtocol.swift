import Foundation

/// Fixed values of the wire format (spec F2, part C).
public enum IPCLimits {
    public static let version = 1
    /// A request larger than this is refused, whole.
    public static let maxMessageBytes = 1_048_576
}

/// One request per connection: a single JSON line,
/// `{"v":1,"kind":"event","pane":"<uuid>","hook":"Stop","payload":{…}}`. `payload` is the hook's own JSON, untouched.
public struct IPCRequest: Equatable, Sendable {
    public let version: Int
    public let kind: String
    public let pane: String
    public let hook: String
    public let payload: Data

    public static let eventKind = "event"
    /// F7.5: a `PreToolUse` that waits for Smalti's decision on the same connection.
    public static let guardKind = "guard"
    /// F10: `smalti review <action> --id <id>` from Neovim's review script; `hook` carries the action.
    public static let reviewKind = "review"
    /// F11: `smalti run` asks for its references' values; see `VaultWire`.
    public static let vaultKind = "vault"

    public init(pane: String, hook: String, payload: Data) {
        self.init(version: IPCLimits.version, kind: Self.eventKind, pane: pane, hook: hook, payload: payload)
    }

    public init(guardFor pane: String, hook: String, payload: Data) {
        self.init(version: IPCLimits.version, kind: Self.guardKind, pane: pane, hook: hook, payload: payload)
    }

    /// `pane` is the asking pane (`SMALTI_PANE_ID`): the app takes the decision only from the review's own pane.
    public init(review action: String, id: String, pane: String) {
        let payload = (try? JSONSerialization.data(withJSONObject: ["id": id])) ?? Data("{}".utf8)
        self.init(version: IPCLimits.version, kind: Self.reviewKind, pane: pane, hook: action, payload: payload)
    }

    init(version: Int, kind: String, pane: String, hook: String, payload: Data) {
        self.version = version
        self.kind = kind
        self.pane = pane
        self.hook = hook
        self.payload = payload
    }
}

/// F7.5: Smalti's answer to a guard request.
public enum IPCDecision: String, Codable, Equatable, Sendable {
    case allow
    case deny
    /// A1: the hook answers `ask`, and Claude's own permission prompt decides.
    case ask
}

/// `{"ok":…,"error":…}`; a guard answer adds `decision` and `reason` (absent in an event's answer).
public struct IPCResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let error: String?
    public let decision: IPCDecision?
    public let reason: String?

    public init(ok: Bool, error: String?, decision: IPCDecision? = nil, reason: String? = nil) {
        self.ok = ok
        self.error = error
        self.decision = decision
        self.reason = reason
    }

    /// Encodes `decision` and `reason` only when present, so an event's answer stays as F2 wrote it.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ok, forKey: .ok)
        try container.encode(error, forKey: .error)
        try container.encodeIfPresent(decision, forKey: .decision)
        try container.encodeIfPresent(reason, forKey: .reason)
    }
}

public enum IPCCodecError: Error, Equatable, Sendable {
    case tooLarge(bytes: Int)
    case malformed(reason: String)
}

public enum IPCCodec {
    /// The request as one line ending in `\n`. A payload that is not a JSON object travels as `{}`.
    public static func encode(_ request: IPCRequest) throws(IPCCodecError) -> Data {
        let payload = (try? JSONSerialization.jsonObject(with: request.payload)) as? [String: Any] ?? [:]
        let object: [String: Any] = [
            "v": request.version, "kind": request.kind, "pane": request.pane, "hook": request.hook, "payload": payload,
        ]
        return try line(object)
    }

    public static func decodeRequest(_ line: Data) throws(IPCCodecError) -> IPCRequest {
        guard line.count <= IPCLimits.maxMessageBytes else { throw .tooLarge(bytes: line.count) }
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
            let version = object["v"] as? Int, let kind = object["kind"] as? String,
            let pane = object["pane"] as? String, let hook = object["hook"] as? String
        else { throw .malformed(reason: "not an IPC request") }
        let payload = (object["payload"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        return IPCRequest(
            version: version, kind: kind, pane: pane, hook: hook, payload: payload ?? Data("{}".utf8))
    }

    public static func encode(_ response: IPCResponse) throws(IPCCodecError) -> Data {
        do {
            return try JSONEncoder().encode(response) + Data([newline])
        } catch {
            throw .malformed(reason: String(describing: error))
        }
    }

    public static func decodeResponse(_ line: Data) throws(IPCCodecError) -> IPCResponse {
        do {
            return try JSONDecoder().decode(IPCResponse.self, from: line)
        } catch {
            throw .malformed(reason: String(describing: error))
        }
    }

    static let newline = UInt8(ascii: "\n")

    private static func line(_ object: [String: Any]) throws(IPCCodecError) -> Data {
        do {
            return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
                + Data([newline])
        } catch {
            throw .malformed(reason: String(describing: error))
        }
    }
}
