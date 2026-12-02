/// A keyed one-way digest of some bytes (HMAC in the adapter, with a key that lives only while the app runs).
public protocol SecretFingerprints: Sendable {
    func fingerprint(_ bytes: ArraySlice<UInt8>) -> [UInt8]
}

/// Masks the vault's values in what Smalti keeps and shows: saved scrollback, timeline, Observatory and logs
/// (spec F11). It keeps no value: per length, a 64-bit rolling hash to find candidates and a keyed fingerprint to
/// confirm them. Each value counts with its `SecretVariants`; matches go leftmost first, the longest at a start.
public struct SecretMasker: Sendable {
    private struct Candidate: Sendable, Equatable {
        let fingerprint: [UInt8]
        let replacement: [UInt8]
    }

    private struct Match {
        let start: Int
        let length: Int
        let replacement: [UInt8]
    }

    private static let base: UInt64 = 1_099_511_628_211

    private let candidates: [Int: [UInt64: [Candidate]]]
    private let fingerprints: (any SecretFingerprints)?

    public static let empty = SecretMasker()

    private init() {
        candidates = [:]
        fingerprints = nil
    }

    public init(secrets: [(value: [UInt8], replacement: String)], fingerprints: some SecretFingerprints) {
        var table: [Int: [UInt64: [Candidate]]] = [:]
        for secret in secrets {
            for fragment in SecretVariants.fragments(of: secret.value) {
                let candidate = Candidate(
                    fingerprint: fingerprints.fingerprint(fragment[...]), replacement: Array(secret.replacement.utf8))
                table[fragment.count, default: [:]][Self.hash(fragment[...]), default: []].append(candidate)
            }
        }
        candidates = table
        self.fingerprints = fingerprints
    }

    public var isEmpty: Bool { candidates.isEmpty }

    /// How many fingerprints it holds (each value counts once per variant).
    public var patternCount: Int { candidates.values.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } } }

    /// This masker and `other`'s patterns, each once (review 2, M7): a value changed or deleted in this run of the
    /// app is still masked. `other`'s fingerprints are kept; both come from the same key while the app runs.
    public func merging(_ other: SecretMasker) -> SecretMasker {
        var table = candidates
        for (length, byHash) in other.candidates {
            for (hash, found) in byHash {
                var kept = table[length, default: [:]][hash, default: []]
                for candidate in found where !kept.contains(candidate) { kept.append(candidate) }
                table[length, default: [:]][hash] = kept
            }
        }
        return SecretMasker(candidates: table, fingerprints: other.fingerprints ?? fingerprints)
    }

    private init(candidates: [Int: [UInt64: [Candidate]]], fingerprints: (any SecretFingerprints)?) {
        self.candidates = candidates
        self.fingerprints = fingerprints
    }

    public func masked(_ text: String) -> String {
        guard let fingerprints, !candidates.isEmpty else { return text }
        let bytes = Array(text.utf8)
        let found = matches(in: bytes, fingerprints: fingerprints)
        guard !found.isEmpty else { return text }
        var out: [UInt8] = []
        var position = 0
        for match in found where match.start >= position {
            out += bytes[position..<match.start]
            out += match.replacement
            position = match.start + match.length
        }
        out += bytes[position...]
        return String(decoding: out, as: UTF8.self)
    }

    private func matches(in bytes: [UInt8], fingerprints: any SecretFingerprints) -> [Match] {
        var found: [Match] = []
        for (length, table) in candidates where length <= bytes.count {
            var hash = Self.hash(bytes[0..<length])
            let top = Self.power(length - 1)
            var start = 0
            while true {
                if let hits = table[hash] {
                    let digest = fingerprints.fingerprint(bytes[start..<(start + length)])
                    if let hit = hits.first(where: { $0.fingerprint == digest }) {
                        found.append(Match(start: start, length: length, replacement: hit.replacement))
                    }
                }
                guard start + length < bytes.count else { break }
                hash = (hash &- UInt64(bytes[start]) &* top) &* Self.base &+ UInt64(bytes[start + length])
                start += 1
            }
        }
        return found.sorted { $0.start == $1.start ? $0.length > $1.length : $0.start < $1.start }
    }

    private static func hash(_ bytes: ArraySlice<UInt8>) -> UInt64 {
        bytes.reduce(0) { $0 &* base &+ UInt64($1) }
    }

    private static func power(_ exponent: Int) -> UInt64 {
        (0..<max(exponent, 0)).reduce(1) { result, _ in result &* base }
    }
}
