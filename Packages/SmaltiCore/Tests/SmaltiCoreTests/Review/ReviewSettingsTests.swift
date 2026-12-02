import Testing

@testable import SmaltiCore

/// Spec F10: `[review]`, off by default.
@Suite("Review settings")
struct ReviewSettingsTests {
    @Test func standardIsOff() {
        #expect(ReviewSettings.standard.isEnabled == false)
    }

    @Test func standardBaseBranches() {
        #expect(ReviewSettings.standard.baseBranches == ["develop", "main", "master"])
    }

    @Test func standardHasNoExtraCommands() {
        #expect(ReviewSettings.standard.commands.isEmpty)
    }

    @Test func emptyBaseBranchesKeepTheStandardOnes() {
        let settings = ReviewSettings(isEnabled: true, baseBranches: [], commands: [])

        #expect(settings.baseBranches == ReviewSettings.standard.baseBranches)
    }

    @Test func commandsCollapseWhitespace() {
        let settings = ReviewSettings(isEnabled: true, baseBranches: ["main"], commands: ["  vercel   --prod "])

        #expect(settings.commands == ["vercel --prod"])
    }

    @Test func blankCommandsAreDropped() {
        let settings = ReviewSettings(isEnabled: true, baseBranches: ["main"], commands: ["   ", "fly deploy"])

        #expect(settings.commands == ["fly deploy"])
    }
}
