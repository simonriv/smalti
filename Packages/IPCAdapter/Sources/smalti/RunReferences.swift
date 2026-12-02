import Darwin
import Foundation
import SmaltiCore

/// F11: `smalti run [--env <entorno>] [--env-file <archivo>]… [--] <programa> [argumentos…]`.
struct RunOptions: Equatable {
    var environment: VaultEnvironment?
    var envFiles: [String]
    var program: String
    var arguments: [String]

    /// The options end at `--` or at the first word that is not one: everything after belongs to the program.
    static func parse(_ arguments: [String]) throws(RunProblem) -> RunOptions {
        var environment: VaultEnvironment?
        var envFiles: [String] = []
        var index = 0
        scan: while index < arguments.count {
            switch arguments[index] {
            case "--":
                index += 1
                break scan
            case "--env":
                guard index + 1 < arguments.count, let chosen = VaultEnvironment(arguments[index + 1]) else {
                    throw .usage
                }
                environment = chosen
                index += 2
            case "--env-file":
                guard index + 1 < arguments.count else { throw .usage }
                envFiles.append(arguments[index + 1])
                index += 2
            case let word where word.hasPrefix("-"):
                throw .usage
            default:
                break scan
            }
        }
        guard index < arguments.count else { throw .usage }
        return RunOptions(
            environment: environment, envFiles: envFiles, program: arguments[index],
            arguments: Array(arguments[(index + 1)...]))
    }
}

enum RunProblem: Error, Equatable {
    case usage
    /// Variables with references to different environments, and those environments.
    case conflict(variables: [String], environments: [String])
    /// An `--env-file` that cannot be read.
    case unreadable(String)
}

/// Where `smalti run` looks for references: its environment, `--env-file`s, and the `.env*` files of the current
/// folder and of the project's root.
struct RunSources: Sendable {
    let environment: [String: String]
    let directory: String
    let root: String
    let envFiles: [String]
}

/// Spec F11 (C3): which variables `smalti run` resolves.
enum RunReferences {
    static func collect(_ sources: RunSources, chosen: VaultEnvironment?) -> Result<
        [String: SecretReference], RunProblem
    > {
        var candidates: [String: [SecretReference]] = [:]
        for (name, value) in sources.environment {
            if let reference = SecretReference(parsing: value) { candidates[name, default: []].append(reference) }
        }
        let files: [String]
        switch filesToRead(sources) {
        case .success(let found): files = found
        case .failure(let problem): return .failure(problem)
        }
        for file in files {
            guard let bytes = FileManager.default.contents(atPath: file) else { continue }
            for entry in EnvFile(bytes: Array(bytes)).entries {
                guard let reference = entry.reference else { continue }
                let name = entry.name.raw
                // A variable already set to a plain value wins over the files, as dotenv does.
                if let current = sources.environment[name], SecretReference(parsing: current) == nil { continue }
                candidates[name, default: []].append(reference)
            }
        }
        return choose(candidates, chosen: chosen)
    }

    private static func choose(_ candidates: [String: [SecretReference]], chosen: VaultEnvironment?) -> Result<
        [String: SecretReference], RunProblem
    > {
        if let chosen {
            return .success(candidates.compactMapValues { $0.first { $0.environment == chosen } })
        }
        let clashing = candidates.filter { Set($0.value.map(\.environment)).count > 1 }
        guard clashing.isEmpty else {
            let environments = Set(clashing.values.flatMap { $0.map(\.environment.raw) })
            return .failure(.conflict(variables: clashing.keys.sorted(), environments: environments.sorted()))
        }
        return .success(candidates.compactMapValues(\.first))
    }

    /// `--env-file`s first, then the folder's `.env*`, then the root's; `.local` files before the others.
    private static func filesToRead(_ sources: RunSources) -> Result<[String], RunProblem> {
        for file in sources.envFiles where !FileManager.default.isReadableFile(atPath: file) {
            return .failure(.unreadable(file))
        }
        let folders = sources.root == sources.directory ? [sources.directory] : [sources.directory, sources.root]
        return .success(sources.envFiles + folders.flatMap(dotEnvFiles(in:)))
    }

    private static func dotEnvFiles(in folder: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.filter { EnvFileKind.environment(forFileNamed: $0) != nil }
            .sorted { ($0.hasSuffix(".local") ? 0 : 1, $0) < ($1.hasSuffix(".local") ? 0 : 1, $1) }
            .map { folder + "/" + $0 }
    }
}

/// The top of the checkout `directory` is in: the nearest folder with a `.git` (a folder, or a worktree's file),
/// else `directory` itself. Its `.env*` are the ones `smalti run` reads; the vault's identity is the main repository
/// (`ProjectIdentity`), which for a worktree is another folder (review 1, I6).
enum CheckoutRoot {
    static func of(_ directory: String, files: some TreeFiles) -> String {
        var folder = files.realPath(directory)
        while true {
            if files.kind(at: folder + "/.git") != nil { return folder }
            let parent = (folder as NSString).deletingLastPathComponent
            guard parent != folder, !parent.isEmpty else { return files.realPath(directory) }
            folder = parent
        }
    }
}

/// The real folder tree, for `ProjectIdentity` (the app has its own in ProjectContextAdapter; the CLI links less).
struct CLITreeFiles: TreeFiles {
    func kind(at path: String) -> TreeEntryKind? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return nil }
        return isDirectory.boolValue ? .directory : .file
    }

    func text(at path: String) -> String? { try? String(contentsOfFile: path, encoding: .utf8) }

    func realPath(_ path: String) -> String {
        guard let resolved = Darwin.realpath(path, nil) else { return path }
        defer { Darwin.free(resolved) }
        return String(cString: resolved)
    }
}
