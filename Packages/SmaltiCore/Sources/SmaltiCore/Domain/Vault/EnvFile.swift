/// A `.env` read the way Node's `dotenv` (and so Next.js) reads it, keeping where each value sits so a migration
/// rewrites only the values and leaves comments, order, quotes elsewhere and line ends byte for byte (spec F11).
///
/// - `KEY=value`, optionally `export KEY=value`, spaces around `=` allowed.
/// - Unquoted values end at `#` or at the line end and are trimmed.
/// - `'…'` and `` `…` `` are literal; `"…"` expands `\n` and `\r`. Quoted values may span lines.
/// - Lines that are not assignments (comments, blanks, anything else) are not entries.
public struct EnvFile: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let name: SecretName
        public let value: String
        /// The value's bytes in the file, quotes included.
        public let valueRange: Range<Int>
        /// `$NAME` or `${…}` in the value: `dotenv-expand` may resolve it from other variables.
        public let usesExpansion: Bool

        public var reference: SecretReference? { SecretReference(parsing: value) }
    }

    public let bytes: [UInt8]
    public let entries: [Entry]

    public init(bytes: [UInt8]) {
        self.bytes = bytes
        var scanner = EnvScanner(bytes: bytes)
        entries = scanner.entries()
    }

    /// The file with every entry named in `values` holding the new text, unquoted, in place of its value.
    public func replacingValues(_ values: [SecretName: String]) -> [UInt8] {
        var result = bytes
        for entry in entries.reversed() {
            guard let text = values[entry.name] else { continue }
            result.replaceSubrange(entry.valueRange, with: Array(text.utf8))
        }
        return result
    }
}

/// Which vault environment a `.env` file feeds (spec F11), or `nil` for templates and other files.
public enum EnvFileKind {
    public static let templateSuffixes: Set<String> = ["example", "sample", "template", "dist", "defaults"]

    public static func environment(forFileNamed name: String) -> VaultEnvironment? {
        guard name == ".env" || name.hasPrefix(".env.") else { return nil }
        var parts = name.split(separator: ".", omittingEmptySubsequences: false).dropFirst(2).map(String.init)
        if let last = parts.last, templateSuffixes.contains(last) { return nil }
        if parts.last == "local" { parts.removeLast() }
        guard !parts.isEmpty else { return name.hasSuffix(".") ? nil : .standard }
        return VaultEnvironment(parts.joined(separator: "."))
    }
}

private struct EnvScanner {
    let bytes: [UInt8]
    var index = 0

    init(bytes: [UInt8]) {
        self.bytes = bytes
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { index = 3 }
    }

    mutating func entries() -> [EnvFile.Entry] {
        var found: [EnvFile.Entry] = []
        while index < bytes.count {
            let lineStart = index
            if let entry = assignment() {
                found.append(entry)
            } else {
                index = lineStart
            }
            skipToNextLine()
        }
        return found
    }

    private mutating func assignment() -> EnvFile.Entry? {
        skipBlanks()
        if hasWord("export"), let after = bytes[safe: index + 6], after == .space || after == .tab {
            index += 6
            skipBlanks()
        }
        let nameStart = index
        while let byte = bytes[safe: index], Self.isNameByte(byte) { index += 1 }
        guard index > nameStart, let name = SecretName(String(decoding: bytes[nameStart..<index], as: UTF8.self))
        else { return nil }
        skipBlanks()
        guard bytes[safe: index] == .equals else { return nil }
        index += 1
        skipBlanks()
        return value(named: name)
    }

    private mutating func value(named name: SecretName) -> EnvFile.Entry? {
        let start = index
        if let quote = bytes[safe: index], quote == .doubleQuote || quote == .singleQuote || quote == .backtick,
            let end = closing(quote, from: index + 1)
        {
            index = end + 1
            // dotenv turns CRLF into LF before parsing (review 1, M7); the file's bytes stay untouched.
            var text = String(decoding: bytes[(start + 1)..<end], as: UTF8.self).replacing("\r\n", with: "\n")
            if quote == .doubleQuote {
                text = text.replacing("\\n", with: "\n").replacing("\\r", with: "\r")
            }
            return EnvFile.Entry(
                name: name, value: text, valueRange: start..<index, usesExpansion: Self.usesExpansion(text))
        }
        while let byte = bytes[safe: index], byte != .newline, byte != .hash { index += 1 }
        var end = index
        while end > start, Self.isBlank(bytes[end - 1]) || bytes[end - 1] == .carriageReturn { end -= 1 }
        let text = String(decoding: bytes[start..<end], as: UTF8.self)
        return EnvFile.Entry(name: name, value: text, valueRange: start..<end, usesExpansion: Self.usesExpansion(text))
    }

    /// The closing quote, skipping `\`-escaped ones; `nil` when the value never closes (then it is read unquoted).
    private func closing(_ quote: UInt8, from start: Int) -> Int? {
        var position = start
        while position < bytes.count {
            if bytes[position] == .backslash {
                position += 2
                continue
            }
            if bytes[position] == quote { return position }
            position += 1
        }
        return nil
    }

    private mutating func skipToNextLine() {
        while let byte = bytes[safe: index], byte != .newline { index += 1 }
        index += 1
    }

    private mutating func skipBlanks() {
        while let byte = bytes[safe: index], Self.isBlank(byte) { index += 1 }
    }

    private func hasWord(_ word: String) -> Bool {
        let utf8 = Array(word.utf8)
        return index + utf8.count <= bytes.count && Array(bytes[index..<(index + utf8.count)]) == utf8
    }

    private static func isBlank(_ byte: UInt8) -> Bool { byte == .space || byte == .tab }

    private static func isNameByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
            UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "."), UInt8(ascii: "-"):
            true
        default: false
        }
    }

    /// `$` followed by `{`, a letter or `_`, and not escaped with `\`.
    static func usesExpansion(_ text: String) -> Bool {
        let utf8 = Array(text.utf8)
        for (position, byte) in utf8.enumerated() where byte == UInt8(ascii: "$") {
            if position > 0, utf8[position - 1] == .backslash { continue }
            guard let next = utf8[safe: position + 1] else { continue }
            let isStart =
                next == UInt8(ascii: "{") || next == UInt8(ascii: "_")
                || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(next)
                || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(next)
            if isStart { return true }
        }
        return false
    }
}

extension UInt8 {
    fileprivate static let space = UInt8(ascii: " ")
    fileprivate static let tab = UInt8(ascii: "\t")
    fileprivate static let newline = UInt8(ascii: "\n")
    fileprivate static let carriageReturn = UInt8(ascii: "\r")
    fileprivate static let hash = UInt8(ascii: "#")
    fileprivate static let equals = UInt8(ascii: "=")
    fileprivate static let doubleQuote = UInt8(ascii: "\"")
    fileprivate static let singleQuote = UInt8(ascii: "'")
    fileprivate static let backtick = UInt8(ascii: "`")
    fileprivate static let backslash = UInt8(ascii: "\\")
}

extension Array {
    fileprivate subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
