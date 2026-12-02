import Testing

@testable import SmaltiCore

/// Spec F10, C2: which commands integrate and so wait for a review.
@Suite("Integration commands")
struct IntegrationCommandsTests {
    private static let settings = ReviewSettings(
        isEnabled: true, baseBranches: ["develop"], commands: ["vercel --prod"])

    private func first(_ command: String) -> IntegrationCommand? {
        IntegrationCommands.first(in: command, settings: Self.settings, home: "/Users/test")
    }

    @Test(arguments: [
        "git push",
        "git push origin feature/x",
        "git -c core.x=1 push",
        "git --no-pager push",
        "git --git-dir=.git push",
        "git --git-dir .git push",
        "git --work-tree app push",
        "git --namespace x push",
        "git merge develop",
        "git merge --continue",
        "gh pr merge 12 --squash",
        "sh -c 'git push'",
        "cd web && git push",
        "eval \"git push\"",
        "echo $(git push)",
        "sudo git push",
        "npx vercel --prod",
        "vercel --prod --yes",
    ])
    func integrates(_ command: String) {
        #expect(first(command) != nil)
    }

    @Test(arguments: [
        "git push --dry-run",
        "git push -n",
        "git merge --abort",
        "git merge --quit",
        "git status",
        "git log --grep push",
        "gh pr view 12",
        "gh pr create",
        "gh merge",
        "vercel",
        "vercel deploy",
        "echo \"git push\"",
        "",
    ])
    func doesNotIntegrate(_ command: String) {
        #expect(first(command) == nil)
    }

    @Test func gitDirectoryOptionIsKept() {
        #expect(first("git -C ../app push")?.directory == "../app")
    }

    @Test func plainPushHasNoDirectory() {
        #expect(first("git push")?.directory == nil)
    }

    @Test func textIsTheMatchedCommand() {
        #expect(first("cd web && git push origin x")?.text == "git push origin x")
    }

    @Test func configuredPrefixNeedsEveryWordInOrder() {
        #expect(first("vercel --yes --prod") == nil)
    }

    @Test func noConfiguredCommandsMatchesOnlyGit() {
        let plain = ReviewSettings(isEnabled: true, baseBranches: ["main"], commands: [])

        #expect(IntegrationCommands.first(in: "vercel --prod", settings: plain, home: "/Users/test") == nil)
    }
}
