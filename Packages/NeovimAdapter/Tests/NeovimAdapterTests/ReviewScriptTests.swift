import Foundation
import SmaltiCore
import Testing

@testable import NeovimAdapter

/// A repository with `main` and a `feature/x` commit that adds, modifies, renames, deletes and adds a binary.
private struct ReviewRepo {
    let root: String
    let base: String
    let head: String

    init(in folder: URL) throws {
        let url = folder.appending(path: "repo")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        root = url.path(percentEncoded: false).hasSuffix("/") ? String(url.path.dropLast()) : url.path
        try Self.git(["init", "-q", "-b", "main"], in: root)
        try Self.write("one\ntwo\nthree\nfour\nfive\n", to: "app.txt", in: root)
        try Self.write("keep me\n", to: "old.txt", in: root)
        try Self.write("bye\n", to: "gone.txt", in: root)
        try Self.git(["add", "-A"], in: root)
        try Self.git(["commit", "-q", "-m", "base"], in: root)
        base = try Self.git(["rev-parse", "HEAD"], in: root)
        try Self.git(["checkout", "-q", "-b", "feature/x"], in: root)
        try Self.write("one\nTWO\nthree\nfour\nfive\nsix\n", to: "app.txt", in: root)
        try Self.git(["mv", "old.txt", "new.txt"], in: root)
        try Self.git(["rm", "-q", "gone.txt"], in: root)
        try Data([0, 1, 2, 0]).write(to: URL(filePath: root).appending(path: "blob.bin"))
        try Self.git(["add", "-A"], in: root)
        try Self.git(["commit", "-q", "-m", "work"], in: root)
        head = try Self.git(["rev-parse", "HEAD"], in: root)
    }

    var files: [ChangedFile] {
        [
            ChangedFile(path: "app.txt", status: .modified),
            ChangedFile(path: "blob.bin", status: .added, isBinary: true),
            ChangedFile(path: "gone.txt", status: .deleted),
            ChangedFile(path: "new.txt", oldPath: "old.txt", status: .renamed),
        ]
    }

    static func write(_ text: String, to path: String, in root: String) throws {
        try Data(text.utf8).write(to: URL(filePath: root).appending(path: path))
    }

    @discardableResult
    static func git(_ arguments: [String], in root: String) throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/git")
        process.arguments =
            ["-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"]
            + arguments
        process.currentDirectoryURL = URL(filePath: root)
        process.environment = ["HOME": root, "GIT_CONFIG_NOSYSTEM": "1"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
}

/// What the script shows, as `SmaltiReview.snapshot()` reports it.
private struct Snapshot: Decodable {
    let file: String
    let list: [String]
    let statusline: String
    let mouse: String
    let diffWindows: Int
    let modifiable: [Bool]
    let comments: Int
    let headLines: [String]
}

/// Spec F10, C9 and C10: Neovim's review mode, driven only with the keys of its help line.
@Suite("Review script in Neovim", .serialized, .enabled(if: TestNeovim.isAvailable))
struct ReviewScriptTests {
    private let folder = URL(filePath: "/private/tmp/smalti-rs-\(UUID().uuidString.prefix(8))")
    private let id = UUID()

    private func start(draft: String? = nil) throws -> (TestNeovim, ReviewRepo, String) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let repo = try ReviewRepo(in: folder)
        if let draft { try Data(draft.utf8).write(to: folder.appending(path: "draft.json")) }
        let log = folder.appending(path: "cli.log").path
        let cli = folder.appending(path: "smalti").path
        try Data("#!/bin/sh\necho \"$@\" >> '\(log)'\n".utf8).write(to: URL(filePath: cli))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli)
        let changeSet = ReviewChangeSet(
            root: repo.root, headBranch: "feature/x", baseBranch: "main", baseRevision: repo.base,
            headRevision: repo.head, files: repo.files, uncommittedCount: 0)
        let manifest = ReviewManifest(
            id: id, changeSet: changeSet,
            setup: .init(
                draft: folder.appending(path: "draft.json").path, cli: cli, texts: .spanish,
                colors: ReviewManifest.Colors(
                    accent: "#7AA2F7", added: "#1E3A2A", deleted: "#3A1E24", changed: "#2A2F45", text: "#E6E6E6",
                    muted: "#8A8F98")))
        let manifestPath = folder.appending(path: "manifest.json").path
        try ReviewLaunch.write(manifest, to: manifestPath)
        let nvim = try TestNeovim(
            arguments: ["-u", try #require(ReviewLaunch.scriptPath)],
            environment: ["SMALTI_REVIEW_MANIFEST": manifestPath])
        try waitUntilReady(nvim)
        return (nvim, repo, log)
    }

    /// Keys sent before the script is ready are dropped on purpose (they were typed for something else).
    private func waitUntilReady(_ nvim: TestNeovim) throws {
        for _ in 0..<100 {
            let ready = try? NeovimRPC.call(
                socket: nvim.socket, method: "nvim_exec_lua",
                params: [.string("return vim.g.smalti_review_ready == true"), .array([])], timeout: 1)
            if ready == .bool(true) { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
        Issue.record("the review script never got ready")
    }

    private func input(_ keys: String, _ nvim: TestNeovim) throws {
        _ = try NeovimRPC.call(socket: nvim.socket, method: "nvim_input", params: [.string(keys)], timeout: 2)
        Thread.sleep(forTimeInterval: 0.15)
    }

    private func snapshot(_ nvim: TestNeovim) throws -> Snapshot {
        let value = try NeovimRPC.call(
            socket: nvim.socket, method: "nvim_exec_lua",
            params: [.string("return SmaltiReview.snapshot()"), .array([])],
            timeout: 2)
        guard case .string(let json) = value else { throw CocoaError(.coderReadCorrupt) }
        return try JSONDecoder().decode(Snapshot.self, from: Data(json.utf8))
    }

    private func lua(_ code: String, _ nvim: TestNeovim) throws -> MsgPackValue {
        try NeovimRPC.call(
            socket: nvim.socket, method: "nvim_exec_lua", params: [.string(code), .array([])], timeout: 2)
    }

    private func draftInode() throws -> Int {
        let path = folder.appending(path: "draft.json").path
        return try FileManager.default.attributesOfItem(atPath: path)[.systemFileNumber] as? Int ?? -1
    }

    private func draft() throws -> ReviewDraft {
        try JSONDecoder().decode(ReviewDraft.self, from: Data(contentsOf: folder.appending(path: "draft.json")))
    }

    private func cliCalls(_ log: String) -> [String] {
        for _ in 0..<40 where !FileManager.default.fileExists(atPath: log) { Thread.sleep(forTimeInterval: 0.05) }
        let text = (try? String(contentsOfFile: log, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init)
    }

    @Test func opensTheFirstFileAsADiff() throws {
        let (nvim, _, _) = try start()
        defer { _ = nvim }

        let shown = try snapshot(nvim)

        #expect(shown.file == "app.txt")
        #expect(shown.list == ["M app.txt", "A blob.bin", "D gone.txt", "R new.txt"])
        #expect(shown.diffWindows == 2)
        #expect(shown.modifiable == [false, false])
        // A narrow pane cuts the help line at its end, never its first keys.
        #expect(shown.statusline == ReviewTexts.spanish.help + "%<")
        #expect(shown.mouse.contains("a"))
        #expect(shown.headLines == ["one", "TWO", "three", "four", "five", "six"])
    }

    @Test func tabMovesThroughTheFiles() throws {
        let (nvim, _, _) = try start()

        try input("<Tab>", nvim)
        let second = try snapshot(nvim).file
        try input("<S-Tab>", nvim)

        #expect(second == "blob.bin")
        #expect(try snapshot(nvim).file == "app.txt")
    }

    @Test func binaryShowsItsLabelAndNoDiff() throws {
        let (nvim, _, _) = try start()

        try input("<Tab>", nvim)
        let shown = try snapshot(nvim)

        #expect(shown.diffWindows == 0)
        #expect(shown.headLines == ["binario"])
    }

    @Test func renamedFileReadsItsBaseFromTheOldPath() throws {
        let (nvim, _, _) = try start()

        try input("<Tab><Tab><Tab>", nvim)
        let base = try NeovimRPC.call(
            socket: nvim.socket, method: "nvim_exec_lua",
            params: [.string("return SmaltiReview.baseLines()"), .array([])],
            timeout: 2)

        #expect(try snapshot(nvim).file == "new.txt")
        #expect(base == .array([.string("keep me")]))
    }

    @Test func helpKeysWriteCommentsInTwoFilesAndSend() throws {
        let (nvim, _, log) = try start()

        try input("]c", nvim)
        try input("c", nvim)
        try input("Falta el valor<CR>", nvim)
        try input("<Down>V<Down>", nvim)
        try input("c", nvim)
        try input("Rango<CR>", nvim)
        try input("<Down><Down>", nvim)
        try input("c", nvim)
        try input("temporal<CR>", nvim)
        try input("x", nvim)
        try input("<Tab><Tab><Tab>", nvim)
        try input("c", nvim)
        try input("renombrado<CR>", nvim)
        try input("S", nvim)

        #expect(
            try draft().comments == [
                ReviewComment(path: "app.txt", side: .head, lines: 2...2, quote: ["TWO"], text: "Falta el valor"),
                ReviewComment(path: "app.txt", side: .head, lines: 3...4, quote: ["three", "four"], text: "Rango"),
                ReviewComment(path: "new.txt", side: .head, lines: 1...1, quote: ["keep me"], text: "renombrado"),
            ])
        #expect(cliCalls(log) == ["review submit --id \(id.uuidString)"])
    }

    @Test func reopeningKeepsTheSavedComments() throws {
        let saved =
            #"{"version":1,"id":"ID","comments":[{"path":"app.txt","side":"head","start":2,"end":2,"quote":["TWO"],"text":"guardado"}]}"#
        let (nvim, _, _) = try start(draft: saved.replacingOccurrences(of: "ID", with: id.uuidString))

        let shown = try snapshot(nvim)
        try input("S", nvim)

        #expect(shown.comments == 1)
        #expect(shown.list.first == "M app.txt (1)")
        #expect(try draft().comments.map(\.text) == ["guardado"])
    }

    @Test func draftOfAnotherReviewIsIgnored() throws {
        let other =
            #"{"version":1,"id":"00000000-0000-0000-0000-000000000000","comments":[{"path":"app.txt","side":"head","start":1,"end":1,"quote":["one"],"text":"ajeno"}]}"#
        let (nvim, _, _) = try start(draft: other)

        #expect(try snapshot(nvim).comments == 0)
    }

    @Test func helpLineNamesTheRangeKey() throws {
        #expect(ReviewTexts.spanish.help.contains("V rango"))
        #expect(ReviewTexts.english.help.contains("V range"))
    }

    @Test func questionMarkShowsEveryKey() throws {
        let (nvim, _, _) = try start()

        try input("?", nvim)

        #expect(
            try lua("return vim.api.nvim_buf_get_lines(0, 0, -1, false)", nvim)
                == .array(ReviewTexts.spanish.helpDetail.map { .string($0) }))
    }

    @Test func draftIsReplacedNotRewrittenInPlace() throws {
        let (nvim, _, _) = try start()
        try input("c", nvim)
        try input("uno<CR>", nvim)
        let first = try draftInode()

        try input("c", nvim)
        try input("dos<CR>", nvim)

        #expect(try draftInode() != first)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "draft.json.tmp").path))
    }

    @Test func baseCommentOnARenameNamesTheOldPath() throws {
        let (nvim, _, _) = try start()
        try input("<Tab><Tab><Tab>", nvim)

        try input("<C-w>h", nvim)
        try input("c", nvim)
        try input("viejo<CR>", nvim)

        #expect(try draft().comments.first?.path == "old.txt")
        #expect(try draft().comments.first?.side == .base)
    }

    @Test func commentOnTheBaseSide() throws {
        let (nvim, _, _) = try start()

        try input("<C-w>h", nvim)
        try input("ggc", nvim)
        try input("en la base<CR>", nvim)

        #expect(try draft().comments.first?.side == .base)
        #expect(try draft().comments.first?.lines == 1...1)
    }

    @Test func approveWithoutCommentsCallsApprove() throws {
        let (nvim, _, log) = try start()

        try input("A", nvim)

        #expect(cliCalls(log) == ["review approve --id \(id.uuidString)"])
    }

    @Test func approveWithCommentsAsksAndNoKeepsReviewing() throws {
        let (nvim, _, log) = try start()
        try input("c", nvim)
        try input("ojo<CR>", nvim)

        try input("A", nvim)
        try input("n", nvim)

        #expect(try snapshot(nvim).comments == 1)
        #expect(!FileManager.default.fileExists(atPath: log))
    }

    @Test func approveWithCommentsAndYesApproves() throws {
        let (nvim, _, log) = try start()
        try input("c", nvim)
        try input("ojo<CR>", nvim)

        try input("A", nvim)
        try input("s", nvim)

        #expect(cliCalls(log) == ["review approve --id \(id.uuidString)"])
    }

    @Test func escapeCancelsTheComment() throws {
        let (nvim, _, _) = try start()

        try input("c", nvim)
        try input("nada<Esc>", nvim)

        #expect(try snapshot(nvim).comments == 0)
    }

    @Test func editChangesTheCommentUnderTheCursor() throws {
        let (nvim, _, _) = try start()
        try input("c", nvim)
        try input("uno<CR>", nvim)

        try input("e", nvim)
        try input("<C-u>dos<CR>", nvim)

        #expect(try draft().comments.map(\.text) == ["dos"])
    }

    @Test func deleteRemovesTheCommentUnderTheCursor() throws {
        let (nvim, _, _) = try start()
        try input("c", nvim)
        try input("uno<CR>", nvim)

        try input("x", nvim)

        #expect(try draft().comments.isEmpty)
    }

    /// Review 2 (M7): leaving Neovim without `q` still tells Smalti the review was closed, not decided.
    @Test func quittingNeovimAnyWayClosesTheReview() throws {
        let (nvim, _, log) = try start()

        try input(":qa!<CR>", nvim)

        #expect(cliCalls(log) == ["review close --id \(id.uuidString)"])
    }

    @Test func decisionIsNotFollowedByAClose() throws {
        let (nvim, _, log) = try start()

        try input("A", nvim)
        Thread.sleep(forTimeInterval: 0.3)

        #expect(cliCalls(log) == ["review approve --id \(id.uuidString)"])
    }

    @Test func quitClosesWithoutDeciding() throws {
        let (nvim, _, log) = try start()

        try input("q", nvim)

        #expect(cliCalls(log) == ["review close --id \(id.uuidString)"])
    }
}

/// Spec F10 (review 1, M10): a submodule shows the commits it points at, not two empty sides.
@Suite("Review script with a submodule", .serialized, .enabled(if: TestNeovim.isAvailable))
struct ReviewScriptSubmoduleTests {
    private let folder = URL(filePath: "/private/tmp/smalti-rsm-\(UUID().uuidString.prefix(8))")

    @Test func submoduleShowsItsCommits() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let sub = folder.appending(path: "sub").path
        let root = folder.appending(path: "repo").path
        try FileManager.default.createDirectory(atPath: sub, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        try ReviewRepo.git(["init", "-q", "-b", "main"], in: sub)
        try ReviewRepo.write("a\n", to: "a.txt", in: sub)
        try ReviewRepo.git(["add", "-A"], in: sub)
        try ReviewRepo.git(["commit", "-q", "-m", "one"], in: sub)
        let old = try ReviewRepo.git(["rev-parse", "HEAD"], in: sub)
        try ReviewRepo.git(["init", "-q", "-b", "main"], in: root)
        try ReviewRepo.git(["-c", "protocol.file.allow=always", "submodule", "add", "-q", sub, "sub"], in: root)
        try ReviewRepo.git(["commit", "-q", "-m", "base"], in: root)
        let base = try ReviewRepo.git(["rev-parse", "HEAD"], in: root)
        try ReviewRepo.git(["checkout", "-q", "-b", "feature/x"], in: root)
        try ReviewRepo.write("b\n", to: "b.txt", in: root + "/sub")
        try ReviewRepo.git(["add", "-A"], in: root + "/sub")
        try ReviewRepo.git(["commit", "-q", "-m", "two"], in: root + "/sub")
        let new = try ReviewRepo.git(["rev-parse", "HEAD"], in: root + "/sub")
        try ReviewRepo.git(["add", "sub"], in: root)
        try ReviewRepo.git(["commit", "-q", "-m", "bump"], in: root)
        let head = try ReviewRepo.git(["rev-parse", "HEAD"], in: root)
        let manifest = ReviewManifest(
            id: UUID(),
            changeSet: ReviewChangeSet(
                root: root, headBranch: "feature/x", baseBranch: "main", baseRevision: base, headRevision: head,
                files: [ChangedFile(path: "sub", status: .modified)], uncommittedCount: 0),
            setup: .init(
                draft: folder.appending(path: "draft.json").path, cli: "/usr/bin/true", texts: .spanish,
                colors: ReviewManifest.Colors(
                    accent: "#7AA2F7", added: "#1E3A2A", deleted: "#3A1E24", changed: "#2A2F45", text: "#E6E6E6",
                    muted: "#8A8F98")))
        let manifestPath = folder.appending(path: "manifest.json").path
        try ReviewLaunch.write(manifest, to: manifestPath)
        let nvim = try TestNeovim(
            arguments: ["-u", try #require(ReviewLaunch.scriptPath)],
            environment: ["SMALTI_REVIEW_MANIFEST": manifestPath])

        let head1 = try NeovimRPC.call(
            socket: nvim.socket, method: "nvim_exec_lua",
            params: [.string("return vim.api.nvim_buf_get_lines(0, 0, -1, false)"), .array([])], timeout: 2)
        let base1 = try NeovimRPC.call(
            socket: nvim.socket, method: "nvim_exec_lua",
            params: [.string("return SmaltiReview.baseLines()"), .array([])],
            timeout: 2)

        #expect(head1 == .array([.string("Subproject commit \(new)")]))
        #expect(base1 == .array([.string("Subproject commit \(old)")]))
    }
}

/// Spec F10, C10: how the review pane is launched.
@Suite("Review launch")
struct ReviewLaunchTests {
    @Test func commandIsCleanAndOwnScript() throws {
        let command = ReviewLaunch.command(
            nvim: "/opt/homebrew/bin/nvim", socket: "/tmp/s/nvim-x.sock", manifestPath: "/state/reviews/a b.json")
        let script = try #require(ReviewLaunch.scriptPath)

        #expect(
            command
                == "SMALTI_REVIEW_MANIFEST='/state/reviews/a b.json' '/opt/homebrew/bin/nvim' --clean -i NONE --listen '/tmp/s/nvim-x.sock' -u '\(script)'"
        )
        #expect(!command.contains(".config/nvim"))
    }

    @Test func quotesInPathsAreEscaped() {
        let command = ReviewLaunch.command(nvim: "nvim", socket: "/tmp/it's.sock", manifestPath: "/m.json")

        #expect(command.contains(#"'/tmp/it'\''s.sock'"#))
    }

    @Test func scriptShipsWithTheAdapter() throws {
        let path = try #require(ReviewLaunch.scriptPath)

        #expect(FileManager.default.fileExists(atPath: path))
    }

    @Test(arguments: [
        ("NVIM v0.10.0\nBuild type: Release", true), ("NVIM v0.12.6", true), ("NVIM v1.0.0", true),
        ("NVIM v0.9.5", false), ("vim 9.1", false), ("", false),
    ])
    func versionSupport(_ output: String, _ isSupported: Bool) {
        #expect(ReviewLaunch.isSupported(versionOutput: output) == isSupported)
    }

    @Test func manifestCarriesTheSpanishTexts() throws {
        let set = ReviewChangeSet(
            root: "/r", headBranch: "x", baseBranch: "main", baseRevision: "b", headRevision: "h",
            files: [ChangedFile(path: "a", status: .modified)], uncommittedCount: 2)

        let manifest = ReviewManifest(
            id: UUID(), changeSet: set,
            setup: .init(
                draft: "/d.json", cli: "/smalti", texts: .spanish,
                colors: ReviewManifest.Colors(
                    accent: "#1", added: "#2", deleted: "#3", changed: "#4", text: "#5", muted: "#6")))

        #expect(manifest.strings.help == ReviewTexts.spanish.help)
        #expect(manifest.strings.helpDetail == ReviewTexts.spanish.helpDetail)
        #expect(manifest.strings.yesKey == "s")
        #expect(manifest.strings.confirmApproveOne.contains("{count}"))
        #expect(manifest.uncommitted == 2)
    }

    // MARK: - Finding a Neovim the review can run

    private func fakeNvim(printing version: String) throws -> (folder: String, path: String) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "smalti-fake-nvim-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appending(path: "nvim").path(percentEncoded: false)
        try Data("#!/bin/sh\necho '\(version)'\n".utf8).write(to: URL(filePath: path))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return (folder.path(percentEncoded: false), path)
    }

    @Test func supportedNvimIsFoundOnThePath() async throws {
        let fake = try fakeNvim(printing: "NVIM v0.11.2")

        #expect(await ReviewLaunch.supportedNvim(explicit: nil, path: "/nonexistent:" + fake.folder) == fake.path)
    }

    @Test func explicitNvimWins() async throws {
        let fake = try fakeNvim(printing: "NVIM v0.10.0")
        let other = try fakeNvim(printing: "NVIM v0.12.0")

        #expect(await ReviewLaunch.supportedNvim(explicit: fake.path, path: other.folder) == fake.path)
    }

    @Test func oldNvimIsNotSupported() async throws {
        let fake = try fakeNvim(printing: "NVIM v0.9.5")

        #expect(await ReviewLaunch.supportedNvim(explicit: fake.path, path: "") == nil)
    }

    /// Review 2: an old `nvim` first on the PATH does not hide a newer one after it.
    @Test func olderFirstDoesNotHideANewerOne() async throws {
        let old = try fakeNvim(printing: "NVIM v0.9.5")
        let new = try fakeNvim(printing: "NVIM v0.11.0")

        #expect(await ReviewLaunch.supportedNvim(explicit: nil, path: old.folder + ":" + new.folder) == new.path)
    }

    /// Review 2: a shim that hangs gives up within the timeout instead of holding the app.
    @Test func hangingNvimGivesUp() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "smalti-slow-nvim-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appending(path: "nvim").path(percentEncoded: false)
        try Data("#!/bin/sh\nsleep 30\n".utf8).write(to: URL(filePath: path))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        let start = ContinuousClock.now

        let found = await ReviewLaunch.supportedNvim(explicit: path, path: "", timeout: .milliseconds(500))

        #expect(found == nil)
        #expect(ContinuousClock.now - start < .seconds(5))
    }
}
