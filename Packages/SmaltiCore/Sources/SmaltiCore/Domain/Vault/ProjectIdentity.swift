/// What a file is, for walking up a tree.
public enum TreeEntryKind: Sendable {
    case directory
    case file
}

/// Port (F11): just enough of the file system to find a project's root. The CLI and the app both use it.
public protocol TreeFiles {
    func kind(at path: String) -> TreeEntryKind?
    func text(at path: String) -> String?
    func realPath(_ path: String) -> String
}

/// Which project a folder belongs to (spec F11): the main repository of its git tree, so every worktree of a repo
/// shares a vault. A submodule is its own project. Without git, the folder itself.
public enum ProjectIdentity {
    public static func root(of directory: String, files: some TreeFiles) -> ProjectKey {
        let start = files.realPath(directory)
        var folder = start
        while true {
            let marker = join(folder, ".git")
            switch files.kind(at: marker) {
            case .directory: return ProjectKey(path: folder)
            case .file: return ProjectKey(path: mainRoot(of: folder, gitFile: marker, files: files) ?? folder)
            case nil: break
            }
            guard let parent = parent(of: folder) else { return ProjectKey(path: start) }
            folder = parent
        }
    }

    /// The checkout a folder is in: the nearest folder holding `.git` (a directory, or a worktree's or submodule's
    /// file), where its `.env` files live. Without git, the folder itself.
    public static func checkout(of directory: String, files: some TreeFiles) -> String {
        let start = files.realPath(directory)
        var folder = start
        while files.kind(at: join(folder, ".git")) == nil {
            guard let parent = parent(of: folder) else { return start }
            folder = parent
        }
        return folder
    }

    /// A worktree's `.git` file points at `<main>/.git/worktrees/<name>`, whose `commondir` leads to `<main>/.git`.
    private static func mainRoot(of folder: String, gitFile: String, files: some TreeFiles) -> String? {
        guard let line = files.text(at: gitFile)?.split(separator: "\n").first, line.hasPrefix("gitdir:") else {
            return nil
        }
        let gitDir = resolve(String(line.dropFirst("gitdir:".count)).trimmed, against: folder)
        guard let common = files.text(at: join(gitDir, "commondir"))?.trimmed else { return nil }
        return parent(of: files.realPath(resolve(common, against: gitDir)))
    }

    private static func resolve(_ path: String, against base: String) -> String {
        path.hasPrefix("/") ? path : join(base, path)
    }

    static func join(_ base: String, _ name: String) -> String {
        base.hasSuffix("/") ? base + name : base + "/" + name
    }

    static func parent(of path: String) -> String? {
        guard path != "/", let slash = path.lastIndex(of: "/") else { return nil }
        return slash == path.startIndex ? "/" : String(path[..<slash])
    }
}

extension String {
    fileprivate var trimmed: String {
        String(drop(while: \.isWhitespace).reversed().drop(while: \.isWhitespace).reversed())
    }
}
