import Foundation
import Testing

@testable import SmaltiCore

/// Spec F11: the filter `smalti run` applies to its child's output.
@Suite("Output masker")
struct OutputMaskerTests {
    private func masker(_ pairs: [(String, String)]) -> OutputMasker {
        OutputMasker(patterns: pairs.map { MaskPattern(bytes: Array($0.0.utf8), replacement: Array($0.1.utf8)) })
    }

    private func run(_ masker: inout OutputMasker, _ chunks: [String]) -> String {
        var out: [UInt8] = []
        for chunk in chunks { out += masker.feed(Array(chunk.utf8)) }
        out += masker.finish()
        return String(decoding: out, as: UTF8.self)
    }

    private let secret = ("s3cr3t-value", "smalti://prod/KEY")

    @Test func noPatternsPassesEverything() {
        var subject = masker([])

        #expect(run(&subject, ["hello ", "world"]) == "hello world")
    }

    @Test func wholeValueIsReplaced() {
        var subject = masker([secret])

        #expect(run(&subject, ["url=s3cr3t-value;"]) == "url=smalti://prod/KEY;")
    }

    @Test func valueSplitByteByByte() {
        var subject = masker([secret])

        #expect(run(&subject, "xs3cr3t-valuey".map(String.init)) == "xsmalti://prod/KEYy")
    }

    @Test func valueSplitAtTheChunkEdgeIsHeld() {
        var subject = masker([secret])

        let first = subject.feed(Array("a s3cr3t".utf8))

        #expect(String(decoding: first, as: UTF8.self) == "a ")
        #expect(subject.heldCount == 6)
    }

    @Test func similarTextPassesIntact() {
        var subject = masker([secret])

        #expect(run(&subject, ["s3cr3t-valu", "E s3cr3t-val"]) == "s3cr3t-valuE s3cr3t-val")
    }

    @Test func nineSecretsAllReplaced() {
        let pairs = (1...9).map { ("secret-number-\($0)", "R\($0)") }
        var subject = masker(pairs)

        #expect(run(&subject, [pairs.map(\.0).joined(separator: " ")]) == "R1 R2 R3 R4 R5 R6 R7 R8 R9")
    }

    @Test func overlappingPatternsLeftmostWins() {
        var subject = masker([("abcdef12", "A"), ("cdef1234", "B")])

        #expect(run(&subject, ["abcdef1234"]) == "A34")
    }

    @Test func longerPatternWinsAtTheSameStart() {
        var subject = masker([("abcdef12", "SHORT"), ("abcdef1234", "LONG")])

        #expect(run(&subject, ["abcdef12", "34!"]) == "LONG!")
    }

    @Test func shorterPatternWhenTheLongerNeverComes() {
        var subject = masker([("abcdef12", "SHORT"), ("abcdef1234", "LONG")])

        #expect(run(&subject, ["abcdef12", "x"]) == "SHORTx")
    }

    @Test func flushingKeepsStateAndMasksTheRest() {
        var subject = masker([secret])
        var out = subject.feed(Array("> s3cr3t".utf8))

        out += subject.flushHeld()
        out += subject.feed(Array("-value <".utf8))
        out += subject.finish()

        #expect(String(decoding: out, as: UTF8.self) == "> s3cr3tsmalti://prod/KEY <")
    }

    @Test func flushingWithACompleteShorterMatchReplacesIt() {
        var subject = masker([("abcdef12", "SHORT"), ("abcdef1234", "LONG")])
        var out = subject.feed(Array("abcdef12".utf8))

        out += subject.flushHeld()

        #expect(String(decoding: out, as: UTF8.self) == "SHORT")
    }

    @Test func flushedPrefixThatNeverCompletesIsJustText() {
        var subject = masker([secret])
        var out = subject.feed(Array("s3cr3t".utf8))

        out += subject.flushHeld()
        out += subject.feed(Array("-other".utf8))
        out += subject.finish()

        #expect(String(decoding: out, as: UTF8.self) == "s3cr3t-other")
    }

    /// Review 1 (C1): the URL and its password are both patterns; the password is complete inside the held URL.
    private let url = [("postgres://u:secretpass@host/db", "REF"), ("secretpass", "REF")]

    @Test func flushingMasksACompletePatternInsideTheHeldBytes() {
        var subject = masker(url)
        var out = subject.feed(Array("postgres://u:secretpass@host".utf8))

        out += subject.flushHeld()
        out += subject.feed(Array("/db".utf8))
        out += subject.finish()

        #expect(!String(decoding: out, as: UTF8.self).contains("secretpass"))
    }

    @Test func flushingKeepsEveryPatternInProgress() {
        var subject = masker(url)
        var out = subject.feed(Array("postgres://u:sec".utf8))

        out += subject.flushHeld()
        out += subject.feed(Array("retpass@host:5432/db".utf8))
        out += subject.finish()

        #expect(String(decoding: out, as: UTF8.self) == "postgres://u:secREF@host:5432/db")
    }

    @Test func aReleasedTailDoesNotCountAsHeld() {
        var subject = masker(url)
        _ = subject.feed(Array("postgres://u:sec".utf8))

        _ = subject.flushHeld()

        #expect(subject.heldCount == 0)
    }

    @Test func finishReleasesAnUnfinishedPrefix() {
        var subject = masker([secret])

        #expect(run(&subject, ["end s3cr3t-val"]) == "end s3cr3t-val")
    }

    @Test func countsReplacements() {
        var subject = masker([secret])

        _ = run(&subject, ["s3cr3t-value s3cr3t-value"])

        #expect(subject.replacements == 2)
    }

    @Test func nothingHeldWhenNoPrefixMatches() {
        var subject = masker([secret])

        _ = subject.feed(Array("plain text".utf8))

        #expect(subject.heldCount == 0)
    }

    @Test func sixtyFourKilobytesWithFiftySecretsIsFast() {
        let pairs = (0..<50).map { ("secret-\($0)-\(String(repeating: "x", count: 20))", "smalti://prod/K\($0)") }
        let chunk = Array(
            String(repeating: "lorem ipsum dolor sit amet, secret-1 sx ", count: 1_640).utf8.prefix(65_536))
        let clock = ContinuousClock()

        // The best of five: the suite runs in parallel, and one run can lose the CPU for a while.
        let elapsed =
            (0..<5).map { _ in
                var subject = masker(pairs)
                return clock.measure { _ = subject.feed(chunk) }
            }.min() ?? .zero

        // Spec C6: < 1 ms in release; Debug builds of the tests get twenty times that.
        #expect(elapsed < .milliseconds(20))
        // `SMALTI_MEASURE=1 swift test -c release --filter sixtyFour` prints the number for the phase checklist.
        if ProcessInfo.processInfo.environment["SMALTI_MEASURE"] != nil { print("C6 64 KB, 50 secrets: \(elapsed)") }
    }
}
