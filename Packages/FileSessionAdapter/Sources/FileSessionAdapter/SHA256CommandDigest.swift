import CryptoKit
import Foundation
import SmaltiCore

/// `CommandDigest` (spec F7.5 A1): SHA-256 of the command's UTF-8 bytes, in lowercase hex.
public struct SHA256CommandDigest: CommandDigest {
    public init() {}

    public func digest(_ command: String) -> String {
        SHA256.hash(data: Data(command.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
