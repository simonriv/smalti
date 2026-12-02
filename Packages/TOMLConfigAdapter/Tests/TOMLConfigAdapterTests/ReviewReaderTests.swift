import SmaltiCore
import Testing

@testable import TOMLConfigAdapter

/// Spec F10: `[review]` in `config.toml`.
@Suite("Review settings in the TOML")
struct ReviewReaderTests {
    private func parse(_ text: String) throws(ConfigError) -> SmaltiConfig {
        try TOMLConfigParser.parse(text, file: "config.toml")
    }

    @Test func defaultsWhenAbsent() throws {
        #expect(try parse("").review == .standard)
    }

    @Test func reviewTableReads() throws {
        let review = try parse(
            """
            [review]
            enabled = true
            base_branches = ["trunk"]
            commands = ["vercel --prod"]
            """
        ).review

        #expect(review == ReviewSettings(isEnabled: true, baseBranches: ["trunk"], commands: ["vercel --prod"]))
    }

    @Test func missingKeysKeepTheirDefault() throws {
        let review = try parse("[review]\nenabled = true\n").review

        #expect(review.baseBranches == ReviewSettings.standard.baseBranches)
        #expect(review.commands.isEmpty)
    }

    @Test func emptyBaseBranchesKeepTheStandardOnes() throws {
        let review = try parse("[review]\nbase_branches = []\n").review

        #expect(review.baseBranches == ReviewSettings.standard.baseBranches)
    }

    @Test func commandsAreNormalized() throws {
        let review = try parse("[review]\ncommands = [\"  vercel   --prod \"]\n").review

        #expect(review.commands == ["vercel --prod"])
    }

    @Test func wrongTypeNamesTheKey() {
        do {
            _ = try parse("[review]\nenabled = \"sí\"\n")
            Issue.record("a text was accepted as a flag")
        } catch {
            #expect(error.key == "enabled")
            #expect(error.line == 2)
        }
    }

    @Test func unknownKeyRejected() {
        do {
            _ = try parse("[review]\nbase = \"main\"\n")
            Issue.record("an unknown key was accepted")
        } catch {
            #expect(error.key == "base")
        }
    }
}
