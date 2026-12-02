import Darwin
import Foundation
import Security
import SmaltiCore

/// Whether the process at the other end of a socket may receive secrets (spec F11, C11).
public protocol CallerVerifier: Sendable {
    func isTrusted(_ client: Int32) -> Bool
}

/// Trusts only a peer whose running code is valid and whose cdhash is the one of the `smalti` in Smalti's own bundle.
/// The peer is identified by its audit token (`LOCAL_PEERTOKEN`), never by its pid, which can be reused.
public struct CodeSigningCallerVerifier: CallerVerifier {
    private let expectedCDHash: [UInt8]

    public init(expectedCDHash: [UInt8]) {
        self.expectedCDHash = expectedCDHash
    }

    public func isTrusted(_ client: Int32) -> Bool {
        guard let token = Self.auditToken(of: client), let code = Self.guestCode(for: token),
            SecCodeCheckValidity(code, [], nil) == errSecSuccess
        else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        return (try? Self.cdhash(of: staticCode)) == expectedCDHash
    }

    /// The cdhash of the binary at `path` (read when the app starts, never stored: an update changes it).
    public static func cdhash(ofBinaryAt path: String) throws(VaultError) -> [UInt8] {
        var staticCode: SecStaticCode?
        let status = SecStaticCodeCreateWithPath(URL(filePath: path) as CFURL, [], &staticCode)
        guard status == errSecSuccess, let staticCode else {
            throw .unreadable(operation: "read signature of \(path)", cause: "OSStatus \(status)")
        }
        return try cdhash(of: staticCode)
    }

    private static func cdhash(of code: SecStaticCode) throws(VaultError) -> [UInt8] {
        var information: CFDictionary?
        let status = SecCodeCopySigningInformation(code, [], &information)
        guard status == errSecSuccess, let values = information as? [String: Any],
            let unique = values[kSecCodeInfoUnique as String] as? Data
        else { throw .unreadable(operation: "read cdhash", cause: "OSStatus \(status), unsigned or no cdhash") }
        return Array(unique)
    }

    private static func auditToken(of client: Int32) -> Data? {
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(client, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else { return nil }
        return withUnsafeBytes(of: &token) { Data($0) }
    }

    private static func guestCode(for token: Data) -> SecCode? {
        var code: SecCode?
        let attributes = [kSecGuestAttributeAudit: token] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess else { return nil }
        return code
    }
}
