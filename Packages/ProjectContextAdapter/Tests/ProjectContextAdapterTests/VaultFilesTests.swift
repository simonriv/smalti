import Foundation
import SmaltiCore
import Testing

@testable import ProjectContextAdapter

/// Spec F11: the `.env` files and the folder tree, for the migration and the project's identity.
@MainActor
@Suite("Vault files")
struct VaultFilesTests {
    private let root: URL = {
        let url = FileManager.default.temporaryDirectory.appending(path: "smalti-vf-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return URL(filePath: url.path.replacingOccurrences(of: "/var/", with: "/private/var/"))
    }()

    private func git(_ arguments: String..., in folder: URL) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/git")
        process.arguments = ["-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"] + arguments
        process.currentDirectoryURL = folder
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
    }

    @Test func writeKeepsPermissionsAndIsAtomic() throws {
        let file = root.appending(path: ".env")
        try Data("A=1\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)
        let files = FileEnvFiles()

        try files.write(Array("A=smalti://default/A\n".utf8), to: file.path)

        #expect(try files.read(file.path) == Array("A=smalti://default/A\n".utf8))
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o640)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == [".env"])
    }

    /// Review 1 (I5): a worktree's `.env` that links to the main checkout's; the values must leave the target.
    @Test func writingALinkRewritesItsTargetAndKeepsTheLink() throws {
        let target = root.appending(path: "main.env")
        let link = root.appending(path: ".env")
        try Data("A=1\n".utf8).write(to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        try FileEnvFiles().write(Array("A=smalti://default/A\n".utf8), to: link.path)

        #expect(try Data(contentsOf: target) == Data("A=smalti://default/A\n".utf8))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == target.path)
        #expect(try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int == 0o600)
    }

    /// T13: the names right in the folder, hidden files included; a missing folder has none.
    @Test func namesListsTheFolderIncludingHiddenFiles() throws {
        try Data("A=b\n".utf8).write(to: root.appending(path: ".env"))
        try Data().write(to: root.appending(path: "README.md"))
        try FileManager.default.createDirectory(at: root.appending(path: "sub"), withIntermediateDirectories: true)

        let names = FileEnvFiles().names(in: root.path).sorted()

        #expect(names == [".env", "README.md", "sub"])
        #expect(FileEnvFiles().names(in: root.appending(path: "gone").path).isEmpty)
    }

    @Test func missingFileIsAnError() {
        #expect(throws: VaultError.self) { try FileEnvFiles().read(root.appending(path: "nope").path) }
    }

    @Test func committedFileIsInGitHistory() async throws {
        try git("init", "-q", in: root)
        try Data("A=1\n".utf8).write(to: root.appending(path: ".env"))
        try git("add", ".env", in: root)
        try git("commit", "-q", "-m", "x", in: root)
        try git("rm", "-q", "--cached", ".env", in: root)
        try git("commit", "-q", "-m", "y", in: root)

        #expect(await FileEnvFiles().isInGitHistory(root.appending(path: ".env").path))
    }

    @Test func ignoredFileIsNot() async throws {
        try git("init", "-q", in: root)
        try Data("A=1\n".utf8).write(to: root.appending(path: ".env"))

        #expect(await !FileEnvFiles().isInGitHistory(root.appending(path: ".env").path))
    }

    @Test func outsideGitIsNot() async throws {
        try Data("A=1\n".utf8).write(to: root.appending(path: ".env"))

        #expect(await !FileEnvFiles().isInGitHistory(root.appending(path: ".env").path))
    }

    @Test func worktreeResolvesToTheMainRepository() throws {
        let main = root.appending(path: "main repo")
        try FileManager.default.createDirectory(at: main, withIntermediateDirectories: true)
        try git("init", "-q", in: main)
        try Data("x".utf8).write(to: main.appending(path: "f"))
        try git("add", "f", in: main)
        try git("commit", "-q", "-m", "x", in: main)
        try git("worktree", "add", "-q", "--detach", root.appending(path: "wt ñ").path, in: main)

        let project = ProjectIdentity.root(of: root.appending(path: "wt ñ").path, files: FileTreeFiles())

        #expect(project.path == main.path, "got \(project.path)")
    }

    @Test func realPathFollowsLinks() throws {
        let target = root.appending(path: "real")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appending(path: "link"), withDestinationURL: target)

        #expect(FileTreeFiles().realPath(root.appending(path: "link").path) == target.path)
        #expect(FileTreeFiles().kind(at: target.path) == .directory)
    }
}
