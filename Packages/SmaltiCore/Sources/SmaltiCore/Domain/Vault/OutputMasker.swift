/// A secret's bytes and what goes out in their place.
public struct MaskPattern: Equatable, Sendable {
    public let bytes: [UInt8]
    public let replacement: [UInt8]

    public init(bytes: [UInt8], replacement: [UInt8]) {
        self.bytes = bytes
        self.replacement = replacement
    }
}

/// The filter between `smalti run`'s child and the pane (spec F11): bytes go in as the child writes them and come
/// out with every pattern replaced, leftmost first and, at the same start, the longest.
///
/// A tail that could still become a pattern is held until the byte that decides arrives. The caller releases it
/// with `flushHeld()` after a pause (30 ms) so an interactive program never freezes. The release replaces every
/// pattern already complete in the held bytes and lets the rest out; its last bytes stay as an echo (already shown,
/// never shown again) that later bytes are matched against, so any pattern that was in progress, wherever it
/// started, still goes out as its replacement when its rest arrives (review 1, C1).
public struct OutputMasker: Sendable {
    private let trie: MaskTrie
    /// `echo` bytes already emitted, then the bytes still waiting.
    private var buffer: [UInt8] = []
    private var echo = 0
    public private(set) var replacements = 0

    public init(patterns: [MaskPattern]) {
        trie = MaskTrie(patterns)
    }

    /// Bytes waiting for the byte that decides whether they are a secret.
    public var heldCount: Int { buffer.count - echo }

    public mutating func feed(_ bytes: [UInt8]) -> [UInt8] {
        buffer += bytes
        return drain(isFinal: false)
    }

    /// Releases the held tail (the pause ran out); patterns complete in it go out replaced.
    public mutating func flushHeld() -> [UInt8] {
        let seen = buffer
        let out = drain(isFinal: true)
        let kept = min(seen.count, max(trie.longestPattern - 1, 0))
        buffer = Array(seen.suffix(kept))
        echo = buffer.count
        return out
    }

    /// The output ended: everything held goes out, replaced where it completes a pattern.
    public mutating func finish() -> [UInt8] {
        // A final drain decides every byte, so it leaves no buffer and no echo.
        drain(isFinal: true)
    }

    /// Emits what is decided. A position inside the echo was already shown: nothing is emitted for it, but a match
    /// that starts there and ends past it goes out as its replacement.
    private mutating func drain(isFinal: Bool) -> [UInt8] {
        var out: [UInt8] = []
        var index = 0
        while index < buffer.count {
            let walk = trie.walk(buffer, from: index, node: MaskTrie.root)
            if walk.canExtend && !isFinal { break }
            if let match = walk.lastMatch, match.end > echo {
                out += trie.replacement(of: match.pattern)
                replacements += 1
                index = match.end
            } else if let match = walk.lastMatch {
                index = match.end
            } else {
                if index >= echo { out.append(buffer[index]) }
                index += 1
            }
        }
        buffer.removeFirst(index)
        echo = max(0, echo - index)
        return out
    }
}

/// A byte trie of the patterns: a dense table at the root (most bytes start nothing) and short edge lists below.
struct MaskTrie: Sendable {
    static let root: Int32 = 0

    struct Edge: Sendable {
        let byte: UInt8
        let node: Int32
    }

    struct Walk {
        var lastMatch: (pattern: Int32, end: Int)?
        var node: Int32
        /// The walk used every byte and the node still leads somewhere: more bytes could make a (longer) pattern.
        var canExtend: Bool
    }

    private var rootTable = [Int32](repeating: -1, count: 256)
    private var edges: [[Edge]] = [[]]
    private var terminal: [Int32] = [-1]
    private let replacements: [[UInt8]]
    let longestPattern: Int

    init(_ patterns: [MaskPattern]) {
        replacements = patterns.map(\.replacement)
        longestPattern = patterns.map(\.bytes.count).max() ?? 0
        for (index, pattern) in patterns.enumerated() where !pattern.bytes.isEmpty {
            insert(pattern.bytes, as: Int32(index))
        }
    }

    func replacement(of pattern: Int32) -> [UInt8] { replacements[Int(pattern)] }

    func walk(_ bytes: [UInt8], from start: Int, node first: Int32) -> Walk {
        var node = first
        var position = start
        var lastMatch: (pattern: Int32, end: Int)?
        while position < bytes.count, let next = child(of: node, bytes[position]) {
            node = next
            position += 1
            if terminal[Int(node)] >= 0 { lastMatch = (terminal[Int(node)], position) }
        }
        let isAtEnd = position == bytes.count
        return Walk(lastMatch: lastMatch, node: node, canExtend: isAtEnd && !edges[Int(node)].isEmpty)
    }

    private func child(of node: Int32, _ byte: UInt8) -> Int32? {
        if node == Self.root {
            let next = rootTable[Int(byte)]
            return next >= 0 ? next : nil
        }
        return edges[Int(node)].first { $0.byte == byte }?.node
    }

    private mutating func insert(_ bytes: [UInt8], as pattern: Int32) {
        var node = Self.root
        for byte in bytes {
            if let next = child(of: node, byte) {
                node = next
                continue
            }
            let next = Int32(terminal.count)
            terminal.append(-1)
            edges.append([])
            edges[Int(node)].append(Edge(byte: byte, node: next))
            if node == Self.root { rootTable[Int(byte)] = next }
            node = next
        }
        if terminal[Int(node)] < 0 { terminal[Int(node)] = pattern }
    }
}
