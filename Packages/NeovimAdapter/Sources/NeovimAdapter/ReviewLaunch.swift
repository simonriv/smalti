import Foundation
import SmaltiCore

/// What Neovim's review script reads at start (spec F10), from the file `SMALTI_REVIEW_MANIFEST` names.
public struct ReviewManifest: Codable, Equatable, Sendable {
    /// Colors from the active theme's tokens, as `#RRGGBB`.
    public struct Colors: Codable, Equatable, Sendable {
        public let accent: String
        public let added: String
        public let deleted: String
        public let changed: String
        public let text: String
        public let muted: String

        public init(accent: String, added: String, deleted: String, changed: String, text: String, muted: String) {
            self.accent = accent
            self.added = added
            self.deleted = deleted
            self.changed = changed
            self.text = text
            self.muted = muted
        }
    }

    /// The interface words the script shows, in the app's language.
    public struct Strings: Codable, Equatable, Sendable {
        public let help: String
        public let helpDetail: [String]
        public let binary: String
        public let commentTitle: String
        public let confirmApproveOne: String
        public let confirmApproveOther: String
        public let yesKey: String
        public let sendFailed: String
        public let uncommitted: String?
    }

    public let id: String
    public let root: String
    public let base: String
    public let baseBranch: String
    public let head: String
    public let headBranch: String
    public let files: [ChangedFile]
    public let uncommitted: Int
    public let draft: String
    public let cli: String
    public let strings: Strings
    public let colors: Colors

    /// Where the draft goes, the CLI that tells the app, the words and the colors.
    public struct Setup: Sendable {
        public let draft: String
        public let cli: String
        public let texts: ReviewTexts
        public let colors: Colors

        public init(draft: String, cli: String, texts: ReviewTexts, colors: Colors) {
            self.draft = draft
            self.cli = cli
            self.texts = texts
            self.colors = colors
        }
    }

    public init(id: UUID, changeSet: ReviewChangeSet, setup: Setup) {
        let (draft, cli, texts, colors) = (setup.draft, setup.cli, setup.texts, setup.colors)
        self.id = id.uuidString
        root = changeSet.root
        base = changeSet.baseRevision
        baseBranch = changeSet.baseBranch
        head = changeSet.headRevision
        headBranch = changeSet.headBranch
        files = changeSet.files
        uncommitted = changeSet.uncommittedCount
        self.draft = draft
        self.cli = cli
        strings = Strings(
            help: texts.help, helpDetail: texts.helpDetail, binary: texts.binaryLabel, commentTitle: texts.commentTitle,
            confirmApproveOne: texts.confirmApprove.one.raw, confirmApproveOther: texts.confirmApprove.other.raw,
            yesKey: texts.yesKey, sendFailed: texts.sendFailed,
            uncommitted: changeSet.uncommittedCount > 0 ? texts.uncommitted(changeSet.uncommittedCount) : nil)
        self.colors = colors
    }
}

/// How the review pane starts (spec F10): Smalti's own script on a clean Neovim (no user config, no shada), never
/// `~/.config/nvim`.
public enum ReviewLaunch {
    public static let minimumVersion = (major: 0, minor: 10)

    /// The bundled `review.lua`; nil only if the package resources are missing.
    public static var scriptPath: String? {
        Bundle.module.url(forResource: "review", withExtension: "lua")?.path(percentEncoded: false)
    }

    public static func write(_ manifest: ReviewManifest, to path: String) throws(EditorError) {
        let url = URL(filePath: path)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(manifest).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        } catch {
            throw .manifestUnwritable(path: path, reason: error.localizedDescription)
        }
    }

    /// The pane's command line; every path is single-quoted for the shell.
    public static func command(nvim: String, socket: String, manifestPath: String) -> String {
        let script = scriptPath ?? "review.lua"
        return
            "SMALTI_REVIEW_MANIFEST=\(quoted(manifestPath)) \(quoted(nvim)) --clean -i NONE --listen \(quoted(socket))"
            + " -u \(quoted(script))"
    }

    /// Folders where Homebrew puts Neovim: an app opened from the Finder has a `PATH` without them.
    static let usualFolders = ["/opt/homebrew/bin", "/usr/local/bin"]

    /// A Neovim 0.10 or later: `explicit` (tests) if given, else the first `nvim` on `path` or in Homebrew's folders
    /// that is new enough. Each `nvim --version` gets `timeout`: a shim that hangs is skipped, never waited on.
    public static func supportedNvim(explicit: String?, path: String, timeout: Duration = .seconds(2)) async -> String?
    {
        let candidates =
            explicit.map { [$0] }
            ?? (path.split(separator: ":").map(String.init) + usualFolders).map { $0 + "/nvim" }
        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
            if isSupported(versionOutput: await versionOutput(of: candidate, timeout: timeout)) { return candidate }
        }
        return nil
    }

    private static func versionOutput(of nvim: String, timeout: Duration) async -> String {
        let process = Process()
        process.executableURL = URL(filePath: nvim)
        process.arguments = ["--version"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let ended = AsyncStream<Void> { continuation in
            process.terminationHandler = { _ in
                continuation.yield()
                continuation.finish()
            }
        }
        do {
            try process.run()
        } catch {
            return ""
        }
        let finished = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in ended { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        guard finished else {
            process.terminate()
            return ""
        }
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    /// Whether `nvim --version` names 0.10 or later.
    public static func isSupported(versionOutput: String) -> Bool {
        guard let line = versionOutput.split(separator: "\n").first, line.hasPrefix("NVIM v") else { return false }
        let numbers = line.dropFirst("NVIM v".count).split(separator: ".").prefix(2).compactMap { Int($0) }
        guard numbers.count == 2 else { return false }
        return (numbers[0], numbers[1]) >= minimumVersion
    }

    private static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}
