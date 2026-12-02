import Testing

@testable import SmaltiCore

/// Spec F11: masking what Smalti keeps and shows, without keeping the values.
@Suite("Secret masker")
struct SecretMaskerTests {
    /// A keyed stand-in for HMAC: deterministic and not the value itself.
    private struct XorFingerprints: SecretFingerprints {
        func fingerprint(_ bytes: ArraySlice<UInt8>) -> [UInt8] { bytes.map { $0 ^ 0x5A } }
    }

    private func masker(_ secrets: [(String, String)]) -> SecretMasker {
        SecretMasker(secrets: secrets.map { (Array($0.0.utf8), $0.1) }, fingerprints: XorFingerprints())
    }

    @Test func emptyMaskerKeepsText() {
        #expect(SecretMasker.empty.masked("anything s3cr3t-value") == "anything s3cr3t-value")
    }

    /// Review 2 (M7): a value changed or deleted in this run is still masked; the masker only grows until the app
    /// quits, and reading the same vault twice adds nothing.
    @Test func mergingKeepsEarlierValuesAndDoesNotDuplicate() {
        let before = masker([("old-value-123", "smalti://default/K")])
        let after = masker([("new-value-456", "smalti://default/K")])

        let merged = before.merging(after).merging(after)

        #expect(merged.masked("old-value-123 new-value-456") == "smalti://default/K smalti://default/K")
        #expect(before.patternCount > 0)
        #expect(merged.patternCount == before.patternCount + after.patternCount)
        #expect(SecretMasker.empty.merging(after).masked("new-value-456") == "smalti://default/K")
    }

    @Test func replacesTheValue() {
        #expect(masker([("s3cr3t-value", "smalti://prod/K")]).masked("x s3cr3t-value y") == "x smalti://prod/K y")
    }

    @Test func replacesVariants() {
        let subject = masker([("postgres://u:p%40ss1234@h/db", "smalti://prod/DB")])

        #expect(subject.masked("auth failed: p@ss1234") == "auth failed: smalti://prod/DB")
    }

    @Test func replacesSeveralSecretsOfDifferentLengths() {
        let subject = masker([("aaaaaa-1", "A"), ("bbbbbbbbbb-2", "B")])

        #expect(subject.masked("aaaaaa-1/bbbbbbbbbb-2/aaaaaa-1") == "A/B/A")
    }

    @Test func keepsUnicodeAroundAMatch() {
        #expect(masker([("s3cr3t-value", "R")]).masked("ñ→s3cr3t-value←ü") == "ñ→R←ü")
    }

    @Test func doesNotKeepTheValue() {
        let subject = masker([("s3cr3t-value", "R")])

        #expect(!String(describing: subject).contains("s3cr3t-value"))
        #expect(!String(reflecting: subject).contains("s3cr3t"))
    }

    @Test func similarTextIsKept() {
        #expect(masker([("s3cr3t-value", "R")]).masked("s3cr3t-valuE") == "s3cr3t-valuE")
    }
}
