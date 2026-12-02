import Testing

@testable import SmaltiCore

/// Spec F11: which pieces of a secret count as that secret.
@Suite("Secret variants")
struct SecretVariantsTests {
    private func fragments(_ value: String) -> [String] {
        SecretVariants.fragments(of: Array(value.utf8)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Final review (C4): a terminal turns `\n` into `\r\n`, so a multi-line value printed through the child's PTY
    /// reaches the filter with `\r\n`.
    @Test func multiLineValueAlsoCountsWithTerminalLineEnds() {
        #expect(
            fragments("-----BEGIN KEY-----\nMIIBkey\n-----END-----").contains(
                "-----BEGIN KEY-----\r\nMIIBkey\r\n-----END-----"))
        #expect(fragments("a\r\nb-value").filter { $0.contains("\r\r") }.isEmpty)
    }

    @Test func valueItselfComesFirst() {
        #expect(fragments("sk_live_123").first == "sk_live_123")
    }

    @Test func urlPasswordIsItsOwnFragmentDecodedAndEncoded() {
        let found = fragments("postgres://user:p%40ss1234@db.example.com:5432/app")

        #expect(found.contains("p@ss1234"))
        #expect(found.contains("p%40ss1234"))
    }

    @Test func percentEncodedValue() {
        #expect(fragments("a b/c=d&e").contains("a%20b%2Fc%3Dd%26e"))
    }

    @Test func jsonEscapedValue() {
        #expect(fragments("say \"hi\"\\now").contains("say \\\"hi\\\"\\\\now"))
    }

    @Test func jsonEscapesNewlines() {
        #expect(fragments("line1\nline2").contains("line1\\nline2"))
    }

    @Test func shortFragmentsAreDropped() {
        #expect(fragments("abc12").isEmpty)
        #expect(!fragments("postgres://u:pw@host/db").contains("pw"))
    }

    @Test func noRepeats() {
        #expect(fragments("abcdef123") == ["abcdef123"])
    }
}
