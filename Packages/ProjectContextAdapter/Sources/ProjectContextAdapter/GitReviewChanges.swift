import Foundation
import SmaltiCore

/// `ReviewChanges` with git (spec F10): the commits from the merge base with the first base branch that exists
/// (local, then `origin/`) up to `HEAD`. Only commands that read: no index refresh (`--no-optional-locks`), no
/// fetch, no checkout.
public struct GitReviewChanges: ReviewChanges {
    private let git: String
    private let runner: any CommandRunner
    private static let timeout: Duration = .seconds(10)
    /// Options that keep the user's git configuration from changing what is read.
    private static let readOptions = [
        "--no-pager", "--no-optional-locks", "-c", "core.quotepath=off", "-c", "color.ui=false",
    ]

    public init(git: String = "/usr/bin/git", runner: any CommandRunner = SystemCommandRunner()) {
        self.git = git
        self.runner = runner
    }

    public func changes(in directory: String, baseBranches: [String]) async throws(ReviewChangesError)
        -> ReviewChangeSet
    {
        let root = try await repositoryRoot(of: directory)
        let headBranch =
            (try? await run(["symbolic-ref", "--short", "-q", "HEAD"], in: root))?
            .trimmingCharacters(in: .newlines) ?? "HEAD"
        let base = try await baseBranch(baseBranches, current: headBranch, in: root)
        let baseRevision = try await value("merge-base", ["merge-base", "HEAD", base], in: root)
        let headRevision = try await value("rev-parse", ["rev-parse", "HEAD"], in: root)
        let range = [baseRevision, headRevision]
        let statuses = try await read(
            "diff --name-status", ["diff", "--no-ext-diff", "--name-status", "-z", "-M"] + range, in: root)
        // Final review (C1): an empty diff lets the command through, so it must really mean no commits.
        if statuses.isEmpty {
            let commits = try await value(
                "rev-list", ["rev-list", "--count", "\(baseRevision)..\(headRevision)"], in: root)
            guard commits == "0" else { throw .gitFailed(operation: "diff --name-status", reason: "empty output") }
        }
        let counts = try await read(
            "diff --numstat", ["diff", "--no-ext-diff", "--numstat", "-z", "-M"] + range, in: root)
        let porcelain = try await read(
            "status", ["status", "--porcelain=v1", "-z", "--untracked-files=normal"], in: root)
        let binaries = GitDiffParsing.binaryPaths(numstat: counts)
        return ReviewChangeSet(
            root: root, headBranch: headBranch, baseBranch: base, baseRevision: baseRevision,
            headRevision: headRevision,
            files: GitDiffParsing.files(nameStatus: statuses, binaries: binaries).sorted { $0.path < $1.path },
            uncommittedCount: GitDiffParsing.entryCount(porcelain: porcelain))
    }

    /// The first branch of the list that exists, skipping the checked-out one (it cannot be its own base). A local
    /// branch that is behind its `origin/` copy gives way to it: work started from the remote would otherwise show
    /// commits already integrated elsewhere (review 1).
    private func baseBranch(_ candidates: [String], current: String, in root: String) async throws(ReviewChangesError)
        -> String
    {
        for name in candidates where name != current {
            let hasLocal = await exists("refs/heads/\(name)", in: root)
            let hasRemote = await exists("refs/remotes/origin/\(name)", in: root)
            switch (hasLocal, hasRemote) {
            case (true, true):
                return await isAncestor(name, of: "origin/\(name)", in: root) ? "origin/\(name)" : name
            case (true, false): return name
            case (false, true): return "origin/\(name)"
            case (false, false): continue
            }
        }
        throw .noBaseBranch(tried: candidates)
    }

    private func exists(_ ref: String, in root: String) async -> Bool {
        (try? await run(["rev-parse", "--verify", "--quiet", ref], in: root)) != nil
    }

    /// True when `branch` is an ancestor of `other` and not the same commit.
    private func isAncestor(_ branch: String, of other: String, in root: String) async -> Bool {
        guard (try? await run(["merge-base", "--is-ancestor", branch, other], in: root)) != nil else { return false }
        let same = try? await run(["rev-parse", branch, other], in: root)
        let lines = same?.split(separator: "\n") ?? []
        return lines.count == 2 && lines[0] != lines[1]
    }

    /// Only git's own «not a git repository» (exit 128), or a folder that is gone, means there is nothing to review;
    /// a git that times out or cannot start is an error (final review, M4).
    private func repositoryRoot(of directory: String) async throws(ReviewChangesError) -> String {
        guard FileManager.default.fileExists(atPath: directory) else { throw .notARepository(path: directory) }
        let output: String
        do throws(CommandError) {
            output = try await run(["rev-parse", "--show-toplevel"], in: directory)
        } catch .failed(let status) where status == 128 {
            throw .notARepository(path: directory)
        } catch {
            throw .gitFailed(operation: "rev-parse --show-toplevel", reason: Self.reason(error))
        }
        let root = output.trimmingCharacters(in: .newlines)
        guard !root.isEmpty else { throw .gitFailed(operation: "rev-parse --show-toplevel", reason: "empty output") }
        return root
    }

    /// A one-line answer (a revision, a count): empty is an error, never a value (final review, C1).
    private func value(_ operation: String, _ arguments: [String], in root: String) async throws(ReviewChangesError)
        -> String
    {
        let text = try await read(operation, arguments, in: root)
        guard !text.isEmpty else { throw .gitFailed(operation: operation, reason: "empty output") }
        return text
    }

    private func read(_ operation: String, _ arguments: [String], in root: String) async throws(ReviewChangesError)
        -> String
    {
        do {
            return try await run(arguments, in: root).trimmingCharacters(in: .newlines)
        } catch {
            throw .gitFailed(operation: operation, reason: Self.reason(error))
        }
    }

    private func run(_ arguments: [String], in directory: String) async throws(CommandError) -> String {
        try await runner.run(git, Self.readOptions + arguments, in: directory, timeout: Self.timeout)
    }

    private static func reason(_ error: CommandError) -> String {
        switch error {
        case .couldNotStart: "could not start"
        case .timedOut: "timed out"
        case .failed(let status): "exit \(status)"
        }
    }
}

/// Parsing of git's `-z` outputs.
enum GitDiffParsing {
    /// `--name-status -z`: `M\0path\0`, and for renames and copies `R100\0old\0new\0`.
    static func files(nameStatus: String, binaries: Set<String>) -> [ChangedFile] {
        var fields = nameStatus.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)[...]
        var files: [ChangedFile] = []
        while let code = fields.popFirst(), let letter = code.first {
            guard let path = fields.popFirst() else { break }
            switch letter {
            case "R", "C":
                guard let new = fields.popFirst() else { break }
                files.append(
                    ChangedFile(
                        path: new, oldPath: letter == "R" ? path : nil, status: letter == "R" ? .renamed : .added,
                        isBinary: binaries.contains(new)))
            case "A": files.append(ChangedFile(path: path, status: .added, isBinary: binaries.contains(path)))
            case "D": files.append(ChangedFile(path: path, status: .deleted, isBinary: binaries.contains(path)))
            default: files.append(ChangedFile(path: path, status: .modified, isBinary: binaries.contains(path)))
            }
        }
        return files
    }

    /// `--numstat -z`: `added\tdeleted\tpath\0`, or for renames `added\tdeleted\t\0old\0new\0`; binaries show `-`.
    static func binaryPaths(numstat: String) -> Set<String> {
        var fields = numstat.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)[...]
        var binaries: Set<String> = []
        while let entry = fields.popFirst(), !entry.isEmpty {
            let columns = entry.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard columns.count == 3 else { break }
            var path = String(columns[2])
            if path.isEmpty {
                _ = fields.popFirst()
                path = fields.popFirst() ?? ""
            }
            if columns[0] == "-" && columns[1] == "-" { binaries.insert(path) }
        }
        return binaries
    }

    /// `status --porcelain=v1 -z`: `XY path\0`, with the original path as an extra field for renames and copies.
    static func entryCount(porcelain: String) -> Int {
        var fields = porcelain.split(separator: "\0", omittingEmptySubsequences: true)[...]
        var count = 0
        while let entry = fields.popFirst() {
            count += 1
            let codes = entry.prefix(2)
            if codes.contains("R") || codes.contains("C") { _ = fields.popFirst() }
        }
        return count
    }
}
