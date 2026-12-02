/// Which pieces of a secret count as that secret when masking (spec F11): the value, as a terminal prints it, its
/// percent-encoded and JSON-escaped forms and, for a URL with a password, the password alone (decoded and as
/// written). Fragments shorter than `minimumLength` are dropped: they are too common to mask without hiding ordinary
/// text.
public enum SecretVariants {
    public static let minimumLength = 6

    public static func fragments(of value: [UInt8]) -> [[UInt8]] {
        var found: [[UInt8]] = []
        for candidate in [value, terminalLineEnds(value), percentEncoded(value), jsonEscaped(value)]
            + urlPassword(in: value)
        where candidate.count >= minimumLength && !found.contains(candidate) {
            found.append(candidate)
        }
        return found
    }

    /// The value as a terminal prints it: each bare `\n` as `\r\n` (the child's PTY has `ONLCR` on; final review).
    static func terminalLineEnds(_ value: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        for byte in value {
            if byte == UInt8(ascii: "\n"), result.last != UInt8(ascii: "\r") { result.append(UInt8(ascii: "\r")) }
            result.append(byte)
        }
        return result
    }

    /// Every byte outside RFC 3986's unreserved set as `%XX`.
    static func percentEncoded(_ value: [UInt8]) -> [UInt8] {
        value.flatMap { byte -> [UInt8] in
            isUnreserved(byte) ? [byte] : Array("%" + hex(byte)).map { $0.asciiValue ?? 0 }
        }
    }

    /// The value inside a JSON string: `"`, `\` and control characters escaped.
    static func jsonEscaped(_ value: [UInt8]) -> [UInt8] {
        value.flatMap { byte -> [UInt8] in
            switch byte {
            case UInt8(ascii: "\""): Array("\\\"".utf8)
            case UInt8(ascii: "\\"): Array("\\\\".utf8)
            case UInt8(ascii: "\n"): Array("\\n".utf8)
            case UInt8(ascii: "\r"): Array("\\r".utf8)
            case UInt8(ascii: "\t"): Array("\\t".utf8)
            case 0..<0x20: Array(("\\u00" + hex(byte).lowercased()).utf8)
            default: [byte]
            }
        }
    }

    /// `scheme://user:password@host…` → the password as written and percent-decoded.
    static func urlPassword(in value: [UInt8]) -> [[UInt8]] {
        guard let schemeEnd = value.firstRange(of: Array("://".utf8))?.upperBound else { return [] }
        let rest = value[schemeEnd...]
        let authorityEnd = rest.firstIndex { $0 == UInt8(ascii: "/") || $0 == UInt8(ascii: "?") } ?? rest.endIndex
        let authority = rest[..<authorityEnd]
        guard let at = authority.lastIndex(of: UInt8(ascii: "@")),
            let colon = authority[..<at].firstIndex(of: UInt8(ascii: ":"))
        else { return [] }
        let written = Array(authority[(colon + 1)..<at])
        return [written, percentDecoded(written)]
    }

    private static func percentDecoded(_ bytes: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        var index = 0
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "%"), index + 2 < bytes.count,
                let byte = UInt8(String(decoding: bytes[(index + 1)...(index + 2)], as: UTF8.self), radix: 16)
            {
                result.append(byte)
                index += 3
            } else {
                result.append(bytes[index])
                index += 1
            }
        }
        return result
    }

    private static func isUnreserved(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
            UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"),
            UInt8(ascii: "~"):
            true
        default: false
        }
    }

    private static func hex(_ byte: UInt8) -> String {
        let digits = Array("0123456789ABCDEF")
        return String([digits[Int(byte >> 4)], digits[Int(byte & 0x0F)]])
    }
}
