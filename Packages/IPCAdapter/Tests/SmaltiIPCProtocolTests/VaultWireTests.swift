import Foundation
import Testing

@testable import SmaltiIPCProtocol

/// Spec F11: what `smalti run` and the app say to each other over the socket.
@Suite("Vault wire")
struct VaultWireTests {
    private let request = VaultWire.Request(
        pane: "p", directory: "/r/app", references: ["DB": "smalti://prod/DB"], program: "npm", arguments: ["test"])

    @Test func requestTravelsAsAVaultKind() throws {
        let line = try IPCCodec.encode(try VaultWire.ipcRequest(request))

        let decoded = try IPCCodec.decodeRequest(line.dropLast())

        #expect(decoded.kind == IPCRequest.vaultKind)
        #expect(decoded.pane == "p")
        #expect(try VaultWire.request(from: decoded) == request)
    }

    @Test func aRequestWithoutReferencesIsMalformed() throws {
        let ipc = IPCRequest(
            version: IPCLimits.version, kind: IPCRequest.vaultKind, pane: "p", hook: "run", payload: Data("{}".utf8))

        #expect(throws: IPCCodecError.self) { try VaultWire.request(from: ipc) }
    }

    @Test func valuesRoundTripAsBytes() throws {
        let response = VaultWire.Response(values: ["DB": [0, 255, 10, 65]])

        let decoded = try VaultWire.decode(VaultWire.Response.self, from: try VaultWire.line(response).dropLast())

        #expect(decoded.decodedValues() == ["DB": [0, 255, 10, 65]])
        #expect(decoded.error == nil)
    }

    @Test func descriptionsNeverShowValues() {
        let response = VaultWire.Response(values: ["DB": Array("hunter2-secret".utf8)])
        let encoded = Data("hunter2-secret".utf8).base64EncodedString()

        for text in [String(describing: response), String(reflecting: response), "\(response)"] {
            #expect(!text.contains("hunter2"))
            #expect(!text.contains(encoded))
        }
    }

    @Test(arguments: [
        ("missing", Int32(78)), ("conflict", 78), ("cancelled", 77), ("screenLocked", 77), ("untrustedCaller", 77),
        ("unreachable", 69), ("tampered", 69), ("whatever", 69),
    ])
    func exitStatusOfAnError(code: String, status: Int32) {
        #expect(VaultWire.exitStatus(forError: code) == status)
    }

    @Test func endRoundTrips() throws {
        let end = VaultWire.End(exitStatus: nil, signal: 15, replacements: 3)

        #expect(try VaultWire.decode(VaultWire.End.self, from: try VaultWire.line(end).dropLast()) == end)
    }
}
