import Testing

@testable import SmaltiCore

/// Spec F11: reading a `.env` the way Node's `dotenv` does, and rewriting only its values.
@Suite("Env files")
struct EnvFileTests {
    private func file(_ text: String) -> EnvFile { EnvFile(bytes: Array(text.utf8)) }

    private func value(_ text: String, _ name: String = "K") -> String? {
        file(text).entries.last { $0.name.raw == name }?.value
    }

    /// Review 1 (M7): dotenv turns CRLF into LF before it parses, so a multiline value has no \r.
    @Test(arguments: ["\"", "'", "`"])
    func crlfInsideAQuotedValueIsALineFeed(quote: String) {
        #expect(value("K=\(quote)line1\r\nline2\(quote)\r\n") == "line1\nline2")
    }

    @Test func crlfRewriteKeepsTheFileByteForByte() {
        let text = "A=\"x\r\ny\"\r\nK=1\r\n"

        #expect(file(text).replacingValues([:]) == Array(text.utf8))
    }

    /// Mutation (review 1).
    @Test func exportWithATab() { #expect(value("export\tK=abc\n") == "abc") }

    @Test func anUnclosedQuoteDoesNotHideTheNextLines() { #expect(value("A=\"open\nK=abc\n") == "abc") }

    @Test func plainAssignment() { #expect(value("K=abc\n") == "abc") }

    @Test func exportPrefix() { #expect(value("export K=abc\n") == "abc") }

    @Test func spacesAroundEquals() { #expect(value("K = abc  \n") == "abc") }

    @Test func hashInsideDoubleQuotesIsKept() { #expect(value("K=\"a # b\"\n") == "a # b") }

    @Test func hashAfterSpaceStartsAComment() { #expect(value("K=abc # note\n") == "abc") }

    /// Node's `dotenv` (and so Next.js) ends an unquoted value at any `#`.
    @Test func hashEndsAnUnquotedValue() { #expect(value("K=abc#def\n") == "abc") }

    @Test func singleQuotesAreLiteral() { #expect(value("K='a\\nb $X'\n") == "a\\nb $X") }

    @Test func doubleQuotesExpandNewlines() { #expect(value("K=\"a\\nb\"\n") == "a\nb") }

    @Test func doubleQuotedValueSpansLines() { #expect(value("K=\"line1\nline2\"\nJ=x\n") == "line1\nline2") }

    @Test func crlfIsNotPartOfTheValue() { #expect(value("K=abc\r\nJ=x\r\n") == "abc") }

    @Test func byteOrderMarkIsSkipped() {
        #expect(EnvFile(bytes: [0xEF, 0xBB, 0xBF] + Array("K=abc\n".utf8)).entries.first?.name.raw == "K")
    }

    @Test func lastLineWithoutNewline() { #expect(value("J=x\nK=abc") == "abc") }

    @Test func repeatedKeyKeepsBothEntries() {
        #expect(file("K=a\nK=b\n").entries.map(\.value) == ["a", "b"])
    }

    @Test func commentsAndBlankLinesAreNotEntries() {
        #expect(file("# K=x\n\n   \nK=y\n").entries.count == 1)
    }

    @Test func referenceIsRecognized() {
        #expect(file("K=smalti://prod/K\n").entries.first?.reference?.text == "smalti://prod/K")
    }

    @Test func quotedReferenceIsRecognized() {
        #expect(file("K=\"smalti://prod/K\"\n").entries.first?.reference?.text == "smalti://prod/K")
    }

    /// `dotenv-expand` may expand even quoted values: flag them all, the user can still include them.
    @Test(arguments: ["K=${A}x", "K=$A", "K=\"pre$HOME\"", "K='${A}'"]) func expansionIsFlagged(_ line: String) {
        #expect(file(line + "\n").entries.first?.usesExpansion == true)
    }

    @Test(arguments: ["K=price\\$5", "K=a$", "K=$5"]) func literalDollarIsNotExpansion(_ line: String) {
        #expect(file(line + "\n").entries.first?.usesExpansion == false)
    }

    @Test func replacingRewritesOnlyTheValueAndItsQuotes() throws {
        let original = "# db\nexport K=\"a # b\"   # note\r\nJ=keep\n"
        let name = try #require(SecretName("K"))

        let rewritten = file(original).replacingValues([name: "smalti://default/K"])

        #expect(String(decoding: rewritten, as: UTF8.self) == "# db\nexport K=smalti://default/K   # note\r\nJ=keep\n")
    }

    @Test func replacingRewritesEveryRepeatedEntry() throws {
        let name = try #require(SecretName("K"))

        let rewritten = file("K=a\nK=b").replacingValues([name: "R"])

        #expect(String(decoding: rewritten, as: UTF8.self) == "K=R\nK=R")
    }

    @Test func replacingNothingKeepsTheBytes() {
        let bytes: [UInt8] = [0xEF, 0xBB, 0xBF] + Array("K='x'\r\n\n#c".utf8)

        #expect(EnvFile(bytes: bytes).replacingValues([:]) == bytes)
    }

    @Test func emptyValue() { #expect(value("K=\n") == "") }

    @Test func invalidLinesAreIgnored() {
        #expect(file("not a line\nK=v\n= nothing\n").entries.map(\.name.raw) == ["K"])
    }
}

@Suite("Env file environments")
struct EnvFileKindTests {
    @Test(arguments: [
        (".env", "default"), (".env.local", "default"), (".env.production", "production"),
        (".env.production.local", "production"), (".env.staging-eu", "staging-eu"),
    ])
    func environmentFromName(_ name: String, _ expected: String) {
        #expect(EnvFileKind.environment(forFileNamed: name)?.raw == expected)
    }

    @Test(arguments: [
        ".env.example", ".env.sample", ".env.template", ".env.dist", ".env.defaults", ".env.production.example",
        "env", ".envrc", ".env.", "config.env", ".env.pró",
    ])
    func notAnEnvironment(_ name: String) {
        #expect(EnvFileKind.environment(forFileNamed: name) == nil)
    }
}
