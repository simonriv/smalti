import Darwin
import Foundation

/// The values `smalti run` received, in buffers it owns so it can zero them when it ends.
final class SecretBuffers {
    private(set) var values: [String: [UInt8]]

    init(_ values: [String: [UInt8]]) {
        self.values = values
    }

    func wipe() {
        for name in Array(values.keys) {
            values[name]?.withUnsafeMutableBytes { bytes in
                guard let base = bytes.baseAddress else { return }
                _ = memset_s(base, bytes.count, 0, bytes.count)
            }
        }
    }
}

/// The child's `envp`: `NAME=value` C strings this process allocates, zeroes and frees. Secrets override plain
/// variables of the same name.
final class EnvironmentBlock {
    let pointers: [UnsafeMutablePointer<CChar>?]
    private var lengths: [Int] = []

    init(plain: [String: String], secrets: [String: [UInt8]]) {
        var entries: [[UInt8]] = plain.filter { secrets[$0.key] == nil }.map { Array("\($0.key)=\($0.value)".utf8) }
        entries += secrets.map { Array("\($0.key)=".utf8) + $0.value }
        lengths = entries.map(\.count)
        pointers =
            entries.map { entry in
                let pointer = UnsafeMutablePointer<CChar>.allocate(capacity: entry.count + 1)
                entry.withUnsafeBytes { bytes in
                    // `pointer` holds entry.count + 1 bytes; the last one is the terminator.
                    guard let source = bytes.baseAddress else { return }
                    UnsafeMutableRawPointer(pointer).copyMemory(from: source, byteCount: entry.count)
                }
                pointer[entry.count] = 0
                return pointer
            } + [nil]
    }

    func wipe() {
        for (pointer, length) in zip(pointers.compactMap { $0 }, lengths) {
            _ = memset_s(pointer, length, 0, length)
        }
    }

    func free() {
        for pointer in pointers.compactMap({ $0 }) { pointer.deallocate() }
    }
}

/// How the child's standard descriptors are set up.
enum ChildStdio {
    /// A pseudo-terminal of its own (`slave` path) as controlling terminal for stdout, and for stdin when the
    /// CLI's stdin is a terminal too (else stdin is inherited, review 1 M8); stderr to `stderr` when it is a pipe,
    /// else to the terminal too.
    case terminal(slave: String, hasTerminalInput: Bool, stderr: Int32?)
    /// stdin inherited; stdout and stderr to these pipes.
    case pipes(stdout: Int32, stderr: Int32)
}

enum SpawnFailure: Error, Equatable {
    case notFound
    case failed(Int32)

    var exitStatus: Int32 {
        switch self {
        case .notFound: 127
        case .failed: 126
        }
    }
}

/// Starts the child with `posix_spawnp`. Signals the CLI ignores are back to default and none is blocked in the
/// child; only the descriptors the setup names reach it (`POSIX_SPAWN_CLOEXEC_DEFAULT`).
enum ChildProcess {
    static let resetSignals: [Int32] = [SIGINT, SIGTERM, SIGHUP, SIGQUIT, SIGTSTP, SIGUSR1, SIGUSR2, SIGPIPE, SIGTTOU]

    static func spawn(_ argv: [String], environment: EnvironmentBlock, stdio: ChildStdio) throws(SpawnFailure)
        -> pid_t
    {
        var argv = argv
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        var flags = POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        switch stdio {
        case .terminal(let slave, let hasTerminalInput, let stderr):
            flags |= POSIX_SPAWN_SETSID
            argv = [executablePath(), RunCommand.attachTerminal] + argv
            if hasTerminalInput {
                posix_spawn_file_actions_addopen(&actions, 0, slave, O_RDWR, 0)
                posix_spawn_file_actions_adddup2(&actions, 0, 1)
            } else {
                posix_spawn_file_actions_addinherit_np(&actions, 0)
                posix_spawn_file_actions_addopen(&actions, 1, slave, O_RDWR, 0)
            }
            posix_spawn_file_actions_adddup2(&actions, stderr ?? 1, 2)
        case .pipes(let stdout, let stderr):
            posix_spawn_file_actions_addinherit_np(&actions, 0)
            posix_spawn_file_actions_adddup2(&actions, stdout, 1)
            posix_spawn_file_actions_adddup2(&actions, stderr, 2)
        }
        return try start(argv, environment: environment.pointers, actions: &actions, flags: flags)
    }

    /// Starts `argv` in a process group of its own, with this process's descriptors and environment (the terminal
    /// supervisor's program).
    static func spawnInOwnGroup(_ argv: [String]) throws(SpawnFailure) -> pid_t {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        var pointers: [UnsafeMutablePointer<CChar>?] = []
        var cursor = environ
        while let entry = cursor.pointee {
            pointers.append(entry)
            cursor += 1
        }
        return try start(argv, environment: pointers + [nil], actions: &actions, flags: POSIX_SPAWN_SETPGROUP)
    }

    /// This binary's own path, for the terminal step (`RunCommand.attachTerminal`).
    static func executablePath() -> String {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return CommandLine.arguments[0] }
        return String(cString: buffer)
    }

    /// Becomes `argv` in place (`execvp` with this environment): same pid, same descriptors.
    static func replace(_ argv: [String], environment: [UnsafeMutablePointer<CChar>?]) -> SpawnFailure {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        do {
            _ = try start(argv, environment: environment, actions: &actions, flags: POSIX_SPAWN_SETEXEC)
        } catch {
            return error
        }
        return .failed(EINVAL)
    }

    private static func start(
        _ argv: [String], environment: [UnsafeMutablePointer<CChar>?], actions: inout posix_spawn_file_actions_t?,
        flags: Int32
    ) throws(SpawnFailure) -> pid_t {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(
            &attributes, Int16(flags | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        var defaults = sigset_t()
        sigemptyset(&defaults)
        for signal in resetSignals { sigaddset(&defaults, signal) }
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        var mask = sigset_t()
        sigemptyset(&mask)
        posix_spawnattr_setsigmask(&attributes, &mask)
        let arguments = argv.map { strdup($0) } + [nil]
        defer { for argument in arguments { Darwin.free(argument) } }
        var pid: pid_t = 0
        let status = posix_spawnp(&pid, argv[0], &actions, &attributes, arguments, environment)
        guard status == 0 else { throw status == ENOENT ? .notFound : .failed(status) }
        return pid
    }
}

/// `<sys/wait.h>`'s macros, which Swift does not import.
enum WaitStatus {
    static func hasExited(_ status: Int32) -> Bool { status & 0x7F == 0 }
    static func exitCode(_ status: Int32) -> Int32 { (status >> 8) & 0xFF }
    static func isSignaled(_ status: Int32) -> Bool { status & 0x7F != 0 && status & 0x7F != 0x7F }
    static func signal(_ status: Int32) -> Int32 { status & 0x7F }
    static func isStopped(_ status: Int32) -> Bool { status & 0xFF == 0x7F }
}
