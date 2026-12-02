import SmaltiCoreTestSupport
import Testing

@testable import SmaltiCore

/// Spec F11: which project's vault a folder uses.
@Suite("Project identity")
struct ProjectIdentityTests {
    @Test func folderInsideARepoUsesTheRepoRoot() {
        let tree = InMemoryTreeFiles(directories: ["/r/app", "/r/app/.git", "/r/app/src/web"])

        #expect(ProjectIdentity.root(of: "/r/app/src/web", files: tree).path == "/r/app")
    }

    /// T13: ⌘K lists the `.env*` of the checkout the pane is in, which for a worktree is the worktree itself.
    @Test func checkoutIsTheFolderHoldingGitEvenInAWorktree() {
        let tree = InMemoryTreeFiles(
            directories: ["/r/app", "/r/app/.git", "/w/wt", "/w/wt/src"], files: ["/w/wt/.git": "gitdir: x\n"])

        #expect(ProjectIdentity.checkout(of: "/r/app", files: tree) == "/r/app")
        #expect(ProjectIdentity.checkout(of: "/w/wt/src", files: tree) == "/w/wt")
        #expect(ProjectIdentity.checkout(of: "/plain/dir", files: tree) == "/plain/dir")
    }

    @Test func worktreeUsesTheMainRepository() {
        let tree = InMemoryTreeFiles(
            directories: ["/r/app", "/r/app/.git", "/r/app/.git/worktrees/wt", "/w/wt"],
            files: [
                "/w/wt/.git": "gitdir: /r/app/.git/worktrees/wt\n", "/r/app/.git/worktrees/wt/commondir": "../..\n",
            ])

        #expect(ProjectIdentity.root(of: "/w/wt", files: tree).path == "/r/app")
    }

    @Test func relativeGitdirIsResolvedFromTheWorktree() {
        let tree = InMemoryTreeFiles(
            directories: ["/r/app/.git", "/r/app/.git/worktrees/wt", "/r/wt/src"],
            files: ["/r/wt/.git": "gitdir: ../app/.git/worktrees/wt", "/r/app/.git/worktrees/wt/commondir": "../.."])

        #expect(ProjectIdentity.root(of: "/r/wt/src", files: tree).path == "/r/app")
    }

    @Test func submoduleIsItsOwnProject() {
        let tree = InMemoryTreeFiles(
            directories: ["/r/app/.git", "/r/app/.git/modules/lib", "/r/app/lib"],
            files: ["/r/app/lib/.git": "gitdir: ../.git/modules/lib"])

        #expect(ProjectIdentity.root(of: "/r/app/lib", files: tree).path == "/r/app/lib")
    }

    @Test func withoutGitTheFolderItself() {
        let tree = InMemoryTreeFiles(directories: ["/tmp/x/y"])

        #expect(ProjectIdentity.root(of: "/tmp/x/y", files: tree).path == "/tmp/x/y")
    }

    @Test func pathsWithSpacesAndAccents() {
        let tree = InMemoryTreeFiles(directories: [
            "/Users/s/Mis Proyectos/señal/.git", "/Users/s/Mis Proyectos/señal/a b",
        ])

        #expect(
            ProjectIdentity.root(of: "/Users/s/Mis Proyectos/señal/a b", files: tree).path
                == "/Users/s/Mis Proyectos/señal")
    }

    @Test func symlinkedFolderResolvesToTheRealRepo() {
        let tree = InMemoryTreeFiles(directories: ["/real/app/.git", "/real/app/src"], links: ["/link": "/real"])

        #expect(ProjectIdentity.root(of: "/link/app/src", files: tree).path == "/real/app")
    }

    @Test func unreadableGitFileKeepsTheFolder() {
        let tree = InMemoryTreeFiles(directories: ["/r/x"], files: ["/r/x/.git": "garbage"])

        #expect(ProjectIdentity.root(of: "/r/x", files: tree).path == "/r/x")
    }
}
