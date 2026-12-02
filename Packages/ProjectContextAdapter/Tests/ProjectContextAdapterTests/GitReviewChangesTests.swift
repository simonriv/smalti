import Foundation
import SmaltiCore
import Testing

@testable import ProjectContextAdapter

/// A throwaway repository for the review tests (spec F10, C3 and C10).
struct ScratchRepo {
    let root: String

    init() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "smalti-review-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // Foundation keeps /var where git answers /private/var: realpath resolves the way git does.
        guard let resolved = realpath(url.path(percentEncoded: false), nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(resolved) }
        root = String(cString: resolved)
        try git("init", "-q", "-b", "main")
    }

    @discardableResult
    func git(_ arguments: String...) throws -> String {
        try Self.run(arguments, in: root)
    }

    static func run(_ arguments: [String], in directory: String) throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/git")
        process.arguments =
            ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false"]
            + arguments
        process.currentDirectoryURL = URL(filePath: directory)
        process.environment = ["HOME": directory, "GIT_CONFIG_NOSYSTEM": "1", "PATH": "/usr/bin:/bin"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw CocoaError(.executableLoad, userInfo: [NSDebugDescriptionErrorKey: arguments.joined(separator: " ")])
        }
        return String(decoding: data, as: UTF8.self)
    }

    func write(_ path: String, _ text: String) throws {
        let url = URL(filePath: root).appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func writeBytes(_ path: String, _ bytes: [UInt8]) throws {
        try Data(bytes).write(to: URL(filePath: root).appending(path: path))
    }

    func commit(_ message: String) throws {
        try git("add", "-A")
        try git("commit", "-q", "-m", message)
    }

    /// `main` with one file, and `feature/x` checked out from it.
    static func withFeatureBranch() throws -> ScratchRepo {
        let repo = try ScratchRepo()
        try repo.write("keep.txt", "a\n")
        try repo.write("old name.txt", "one\ntwo\nthree\nfour\nfive\n")
        try repo.write("gone.txt", "bye\n")
        try repo.commit("base")
        try repo.git("checkout", "-q", "-b", "feature/x")
        return repo
    }
}

@Suite("Review change set from git", .serialized)
struct GitReviewChangesTests {
    private let changes = GitReviewChanges()

    @Test func firstExistingBaseBranchWins() async throws {
        let repo = try ScratchRepo.withFeatureBranch()
        try repo.git("branch", "develop", "main")
        try repo.write("new.txt", "n\n")
        try repo.commit("work")

        let set = try await changes.changes(in: repo.root, baseBranches: ["develop", "main"])

        #expect(set.baseBranch == "develop")
        #expect(set.headBranch == "feature/x")
        #expect(set.root == repo.root, "\(set.root) vs \(repo.root)")
    }

    @Test func missingBaseBranchesFallThrough() async throws {
        let repo = try ScratchRepo.withFeatureBranch()
        try repo.write("new.txt", "n\n")
        try repo.commit("work")

        let set = try await changes.changes(in: repo.root, baseBranches: ["develop", "main"])

        #expect(set.baseBranch == "main")
    }

    @Test func currentBranchIsNotItsOwnBase() async throws {
        let repo = try ScratchRepo.withFeatureBranch()
        try repo.git("checkout", "-q", "-b", "develop")
        try repo.write("new.txt", "n\n")
        try repo.commit("work")

        let set = try await changes.changes(in: repo.root, baseBranches: ["develop", "main"])

        #expect(set.baseBranch == "main")
        #expect(set.files.map(\.path) == ["new.txt"])
    }

    @Test func remoteBranchIsABase() async throws {
        let origin = try ScratchRepo.withFeatureBranch()
        try origin.git("checkout", "-q", "main")
        let clone = try ScratchRepo()
        try clone.git("remote", "add", "origin", origin.root)
        try clone.git("fetch", "-q", "origin")
        try clone.git("checkout", "-q", "-b", "feature/y", "origin/main")
        try clone.write("new.txt", "n\n")
        try clone.commit("work")

        let set = try await changes.changes(in: clone.root, baseBranches: ["develop", "main"])

        #expect(set.baseBranch == "origin/main")
        #expect(set.files.map(\.path) == ["new.txt"])
    }

    @Test func remoteWinsOverAStaleLocalBranch() async throws {
        let origin = try ScratchRepo.withFeatureBranch()
        try origin.git("checkout", "-q", "main")
        let clone = try ScratchRepo()
        try clone.git("remote", "add", "origin", origin.root)
        try clone.git("fetch", "-q", "origin")
        try clone.git("checkout", "-q", "-b", "main", "origin/main")
        try origin.write("later.txt", "l\n")
        try origin.commit("merged elsewhere")
        try clone.git("fetch", "-q", "origin")
        try clone.git("checkout", "-q", "-b", "feature/y", "origin/main")
        try clone.write("mine.txt", "m\n")
        try clone.commit("work")

        let set = try await changes.changes(in: clone.root, baseBranches: ["main"])

        #expect(set.baseBranch == "origin/main")
        #expect(set.files.map(\.path) == ["mine.txt"])
    }

    @Test func noBaseBranchSaysWhichWereTried() async throws {
        let repo = try ScratchRepo.withFeatureBranch()

        await #expect(throws: ReviewChangesError.noBaseBranch(tried: ["develop", "trunk"])) {
            try await changes.changes(in: repo.root, baseBranches: ["develop", "trunk"])
        }
    }

    @Test func outsideARepository() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "smalti-norepo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.path(percentEncoded: false)

        await #expect(throws: ReviewChangesError.notARepository(path: path)) {
            try await changes.changes(in: path, baseBranches: ["main"])
        }
    }

    @Test func missingFolderIsNotARepository() async {
        await #expect(throws: ReviewChangesError.notARepository(path: "/nonexistent/smalti")) {
            try await changes.changes(in: "/nonexistent/smalti", baseBranches: ["main"])
        }
    }

    @Test func statusesRenamesAndOddNames() async throws {
        let repo = try ScratchRepo.withFeatureBranch()
        try repo.write("keep.txt", "b\n")
        try repo.git("mv", "old name.txt", "nuevo nombre ñ.txt")
        try repo.git("rm", "-q", "gone.txt")
        try repo.write("dir/añadido.txt", "x\n")
        try repo.commit("work")

        let set = try await changes.changes(in: repo.root, baseBranches: ["main"])

        #expect(
            set.files == [
                ChangedFile(path: "dir/añadido.txt", status: .added),
                ChangedFile(path: "gone.txt", status: .deleted),
                ChangedFile(path: "keep.txt", status: .modified),
                ChangedFile(path: "nuevo nombre ñ.txt", oldPath: "old name.txt", status: .renamed),
            ])
    }

    @Test func binaryFilesAreMarked() async throws {
        let repo = try ScratchRepo.withFeatureBranch()
        try repo.writeBytes("image.bin", [0, 1, 2, 0, 255])
        try repo.commit("work")

        let set = try await changes.changes(in: repo.root, baseBranches: ["main"])

        #expect(set.files == [ChangedFile(path: "image.bin", status: .added, isBinary: true)])
    }

    @Test func uncommittedFilesAreCountedNotReviewed() async throws {
        let repo = try ScratchRepo.withFeatureBranch()
        try repo.write("new.txt", "n\n")
        try repo.commit("work")
        try repo.write("keep.txt", "dirty\n")
        try repo.write("loose.txt", "x\n")

        let set = try await changes.changes(in: repo.root, baseBranches: ["main"])

        #expect(set.uncommittedCount == 2)
        #expect(set.files.map(\.path) == ["new.txt"])
    }

    @Test func revisionsAreTheMergeBaseAndHead() async throws {
        let repo = try ScratchRepo.withFeatureBranch()
        let base = try repo.git("rev-parse", "HEAD").trimmingCharacters(in: .newlines)
        try repo.write("new.txt", "n\n")
        try repo.commit("work")
        let head = try repo.git("rev-parse", "HEAD").trimmingCharacters(in: .newlines)

        let set = try await changes.changes(in: repo.root, baseBranches: ["main"])

        #expect(set.baseRevision == base)
        #expect(set.headRevision == head)
    }

    @Test func subfolderFindsTheRoot() async throws {
        let repo = try ScratchRepo.withFeatureBranch()
        try repo.write("dir/a.txt", "x\n")
        try repo.commit("work")

        let set = try await changes.changes(in: repo.root + "/dir", baseBranches: ["main"])

        #expect(set.root == repo.root)
    }

    @Test func readingLeavesTheRepositoryAsItWas() async throws {
        let repo = try ScratchRepo.withFeatureBranch()
        try repo.write("new.txt", "n\n")
        try repo.commit("work")
        try repo.write("keep.txt", "dirty\n")
        let index = URL(filePath: repo.root).appending(path: ".git/index")
        let statusBefore = try repo.git("status", "--porcelain")
        let before = try FileManager.default.attributesOfItem(atPath: index.path(percentEncoded: false))

        _ = try await changes.changes(in: repo.root, baseBranches: ["main"])

        let after = try FileManager.default.attributesOfItem(atPath: index.path(percentEncoded: false))
        #expect(after[.modificationDate] as? Date == before[.modificationDate] as? Date)
        #expect(try repo.git("status", "--porcelain") == statusBefore)
        #expect(try repo.git("stash", "list").isEmpty)
    }
}

/// F10 final review (C1, M4): git output that comes back empty or a git that cannot answer is an error, never an
/// empty change that lets the push through.
@Suite("Review change set with a git that misbehaves")
struct GitReviewChangesFailureTests {
    /// Answers each git call by its subcommand; a missing one fails with exit 1.
    struct FakeRunner: CommandRunner {
        let answers: [String: Result<String, CommandError>]

        func run(_ executable: String, _ arguments: [String], in directory: String, timeout: Duration)
            async throws(CommandError) -> String
        {
            let key =
                arguments.first {
                    ["rev-parse", "symbolic-ref", "merge-base", "diff", "status", "rev-list"].contains($0)
                } ?? ""
            let detail =
                key == "rev-parse"
                ? (arguments.last ?? "")
                : key == "diff" ? (arguments.contains("--numstat") ? "numstat" : "name-status") : ""
            let result =
                answers[key + (detail.isEmpty ? "" : " " + detail)] ?? answers[key] ?? .failure(.failed(status: 1))
            return try result.get()
        }
    }

    private static let healthy: [String: Result<String, CommandError>] = [
        "rev-parse --show-toplevel": .success("/repo\n"), "symbolic-ref": .success("feature/x\n"),
        "rev-parse refs/heads/main": .success("b0\n"), "rev-parse HEAD": .success("h1\n"),
        "merge-base": .success("b0\n"), "diff name-status": .success("M\0a.txt\0"), "diff numstat": .success(""),
        "status": .success(""), "rev-list": .success("1\n"),
    ]

    private func changes(_ overrides: [String: Result<String, CommandError>]) async throws(ReviewChangesError)
        -> ReviewChangeSet
    {
        let answers = Self.healthy.merging(overrides) { $1 }
        return try await GitReviewChanges(runner: FakeRunner(answers: answers)).changes(
            in: "/tmp", baseBranches: ["main"])
    }

    @Test func healthyGitGivesTheChange() async throws {
        #expect(try await changes([:]).files.map(\.path) == ["a.txt"])
    }

    @Test func emptyDiffWithCommitsIsAnError() async {
        await #expect(throws: ReviewChangesError.self) {
            try await changes(["diff name-status": .success(""), "rev-list": .success("2\n")])
        }
    }

    @Test func emptyDiffWithoutCommitsIsEmpty() async throws {
        #expect(try await changes(["diff name-status": .success(""), "rev-list": .success("0\n")]).isEmpty)
    }

    @Test func emptyHeadIsAnError() async {
        await #expect(throws: ReviewChangesError.self) { try await changes(["rev-parse HEAD": .success("")]) }
    }

    @Test func emptyMergeBaseIsAnError() async {
        await #expect(throws: ReviewChangesError.self) { try await changes(["merge-base": .success("\n")]) }
    }

    @Test func gitThatTimesOutIsNotTakenForNoRepository() async {
        await #expect(throws: ReviewChangesError.gitFailed(operation: "rev-parse --show-toplevel", reason: "timed out"))
        {
            try await changes(["rev-parse --show-toplevel": .failure(.timedOut)])
        }
    }

    @Test func exit128IsNoRepository() async {
        await #expect(throws: ReviewChangesError.notARepository(path: "/tmp")) {
            try await changes(["rev-parse --show-toplevel": .failure(.failed(status: 128))])
        }
    }
}
