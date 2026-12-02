import Darwin
import Foundation
import SmaltiCore
import Testing

@testable import IPCAdapter

/// Spec F11 (C11): the app answers only the `smalti` of its own bundle, by the peer's cdhash.
@Suite("Caller verifier")
struct CallerVerifierTests {
    private var ownBinary: String { Bundle.main.executablePath ?? CommandLine.arguments[0] }

    /// A connected pair inside this process: the peer of either end is the test process itself.
    private func pair() throws -> (Int32, Int32) {
        var ends: [Int32] = [0, 0]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        return (ends[0], ends[1])
    }

    @Test func cdhashOfABinaryIsTwentyBytes() throws {
        #expect(try CodeSigningCallerVerifier.cdhash(ofBinaryAt: ownBinary).count == 20)
    }

    @Test func cdhashOfAMissingFileFails() {
        #expect(throws: VaultError.self) { try CodeSigningCallerVerifier.cdhash(ofBinaryAt: "/nope/smalti") }
    }

    @Test func peerWithTheExpectedCDHashIsTrusted() throws {
        let (one, other) = try pair()
        defer { close(one); close(other) }

        let verifier = CodeSigningCallerVerifier(
            expectedCDHash: try CodeSigningCallerVerifier.cdhash(ofBinaryAt: ownBinary))

        #expect(verifier.isTrusted(one))
    }

    @Test func peerWithAnotherCDHashIsNot() throws {
        let (one, other) = try pair()
        defer { close(one); close(other) }

        #expect(!CodeSigningCallerVerifier(expectedCDHash: [UInt8](repeating: 7, count: 20)).isTrusted(one))
    }

    @Test func notASocketIsNotTrusted() throws {
        let expected = try CodeSigningCallerVerifier.cdhash(ofBinaryAt: ownBinary)

        #expect(!CodeSigningCallerVerifier(expectedCDHash: expected).isTrusted(-1))
    }
}
