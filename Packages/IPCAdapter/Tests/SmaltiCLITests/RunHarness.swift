import Darwin
import Foundation
import IPCAdapter
import SmaltiCore
import SmaltiIPCProtocol
import Synchronization

/// F11: what the `smalti run` tests share: the built CLI, a fake app on a temporary socket and a PTY as the pane.
enum RunHarness {
    /// The `smalti` SwiftPM built next to the tests.
    static let binary: String = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: ".build/debug/smalti").path(percentEncoded: false)

    static func temporaryDirectory() throws -> URL {
        let url = URL(filePath: "/tmp").appending(path: "smalti-run-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    struct Outcome: Sendable {
        let pid: Int32
        let status: Int32
        let isSignal: Bool
        let stdout: String
        let stderr: String
    }

    /// Runs `smalti run …` with pipes (no terminal) and waits for it. `posix_spawn` and `waitpid`, not `Process`:
    /// its `waitUntilExit` sometimes never heard of an exit while other suites spawned processes.
    static func run(
        _ arguments: [String], environment: [String: String], in directory: URL, stderrFile: URL? = nil
    ) async throws -> Outcome {
        var output: [Int32] = [-1, -1]
        var errors: [Int32] = [-1, -1]
        guard pipe(&output) == 0, pipe(&errors) == 0 else { throw POSIXError(.EMFILE) }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, output[1], 1)
        if let stderrFile {
            posix_spawn_file_actions_addopen(&actions, 2, stderrFile.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        } else {
            posix_spawn_file_actions_adddup2(&actions, errors[1], 2)
        }
        posix_spawn_file_actions_addchdir_np(&actions, directory.path)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
        let full = ["PATH": "/usr/bin:/bin:/opt/homebrew/bin", "SMALTI_LANGUAGE": "en"].merging(
            environment, uniquingKeysWith: { $1 })
        let argv = ([binary, "run"] + arguments).map { strdup($0) } + [nil]
        let envp = full.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for pointer in argv + envp { free(pointer) } }
        var pid: pid_t = 0
        let status = posix_spawn(&pid, binary, &actions, &attributes, argv, envp)
        close(output[1])
        close(errors[1])
        guard status == 0 else { throw POSIXError(POSIXErrorCode(rawValue: status) ?? .EIO) }
        let (out, err) = (output[0], errors[0])
        let spawned = pid
        return await Task.detached {
            let (stdout, stderr) = readBoth(out, err)
            var wait: Int32 = 0
            while waitpid(spawned, &wait, 0) < 0 && errno == EINTR {}
            let isSignal = wait & 0x7F != 0
            return Outcome(
                pid: spawned, status: isSignal ? wait & 0x7F : (wait >> 8) & 0xFF, isSignal: isSignal,
                stdout: String(decoding: stdout, as: UTF8.self), stderr: String(decoding: stderr, as: UTF8.self))
        }.value
    }

    /// Both pipes to their end, together, so a full one never blocks the child.
    private static func readBoth(_ first: Int32, _ second: Int32) -> (Data, Data) {
        var collected = [first: Data(), second: Data()]
        var open = [first, second]
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while !open.isEmpty {
            var targets = open.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            guard poll(&targets, nfds_t(targets.count), 10_000) > 0 else { break }
            for target in targets where target.revents != 0 {
                let count = read(target.fd, &buffer, buffer.count)
                if count > 0 {
                    collected[target.fd]?.append(contentsOf: buffer.prefix(count))
                } else {
                    open.removeAll { $0 == target.fd }
                    close(target.fd)
                }
            }
        }
        return (collected[first] ?? Data(), collected[second] ?? Data())
    }
}

/// A value shared with background threads.
final class Locked<Value: Sendable>: Sendable {
    private let mutex: Mutex<Value>

    init(_ value: Value) { mutex = Mutex(value) }

    func withLock<Result>(_ body: (inout Value) -> Result) -> Result { mutex.withLock { body(&$0) } }
}

/// The app's side of the socket: trusts every caller and answers each call with `answer`.
@MainActor
final class FakeVaultApp {
    private struct TrustAll: CallerVerifier {
        func isTrusted(_ client: Int32) -> Bool { true }
    }

    let socket: String
    let server: UnixSocketTelemetry
    let calls = Locked<[VaultCallInfo]>([])
    let ends = Locked<[VaultCallEnd]>([])
    private var tasks: [Task<Void, Never>] = []

    init(
        in directory: URL, delay: Duration = .zero,
        answer: @escaping @Sendable (VaultCallInfo) -> Result<[String: [UInt8]], VaultError>
    ) throws {
        socket = directory.appending(path: "smalti.sock").path(percentEncoded: false)
        server = try UnixSocketTelemetry(socketFile: URL(filePath: socket), clock: { Date() }, texts: .english)
        server.acceptVault(VaultSocket(verifier: TrustAll(), waitSeconds: 5))
        let callStream = server.vaultCalls()
        let endStream = server.vaultEnds()
        let calls = self.calls
        let ends = self.ends
        tasks.append(
            Task.detached {
                for await call in callStream {
                    try? await Task.sleep(for: delay)
                    calls.withLock { $0.append(call.info) }
                    call.reply(answer(call.info))
                }
            })
        tasks.append(Task.detached { for await end in endStream { ends.withLock { $0.append(end) } } })
    }

    /// Ends arrive when the CLI's connection closes, a moment after it exits.
    func waitForEnd() async -> VaultCallEnd? {
        for _ in 0..<100 {
            if let end = ends.withLock({ $0.first }) { return end }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return nil
    }

    func stop() {
        server.stop()
        for task in tasks { task.cancel() }
    }
}

/// A pseudo-terminal playing the pane: `smalti` runs with its slave as controlling terminal, as in Smalti.
final class Panel: @unchecked Sendable {
    let master: Int32
    let pid: pid_t
    private let output = Locked(Data())

    /// A shell in the pane running `script`; `$SMALTI_CLI` is the built `smalti`.
    convenience init(shell script: String, environment: [String: String], in directory: URL) throws {
        try self.init(
            program: ["/bin/sh", "-c", script],
            environment: environment.merging(["SMALTI_CLI": RunHarness.binary]) { $1 }, in: directory)
    }

    convenience init(
        _ arguments: [String], environment: [String: String], in directory: URL, rows: UInt16 = 30,
        columns: UInt16 = 100
    ) throws {
        try self.init(
            program: [RunHarness.binary, "run"] + arguments, environment: environment, in: directory,
            size: (rows, columns))
    }

    init(
        program: [String], environment: [String: String], in directory: URL, size: (UInt16, UInt16) = (30, 100)
    ) throws {
        let (rows, columns) = size
        var master: Int32 = -1
        var slave: Int32 = -1
        var size = winsize(ws_row: rows, ws_col: columns, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&master, &slave, nil, nil, &size) == 0 else { throw POSIXError(.EIO) }
        // Safe: ptsname returns a static buffer for a valid master, read at once.
        let name = String(cString: ptsname(master))
        // Held until the CLI has opened it: macOS resets a terminal's size when its last slave closes.
        defer { Darwin.close(slave) }
        _ = fcntl(slave, F_SETFD, FD_CLOEXEC)
        _ = fcntl(master, F_SETFD, FD_CLOEXEC)
        self.master = master
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, name, O_RDWR, 0)
        posix_spawn_file_actions_adddup2(&actions, 0, 1)
        posix_spawn_file_actions_adddup2(&actions, 0, 2)
        posix_spawn_file_actions_addclose(&actions, master)
        posix_spawn_file_actions_addchdir_np(&actions, directory.path)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        let full = ["PATH": "/usr/bin:/bin", "SMALTI_LANGUAGE": "en", "TERM": "xterm-256color"].merging(
            environment, uniquingKeysWith: { $1 })
        // Like a pane's shell, the CLI gets the panel as its controlling terminal (through its own trampoline).
        let argv = ([RunHarness.binary, "__attach-terminal"] + program).map { strdup($0) } + [nil]
        let envp = full.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for pointer in argv + envp { free(pointer) } }
        var pid: pid_t = 0
        let status = posix_spawn(&pid, RunHarness.binary, &actions, &attributes, argv, envp)
        guard status == 0 else { throw POSIXError(POSIXErrorCode(rawValue: status) ?? .EIO) }
        self.pid = pid
        let output = self.output
        Thread.detachNewThread {
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(master, &buffer, buffer.count)
                guard count > 0 else { return }
                output.withLock { $0.append(contentsOf: buffer.prefix(count)) }
            }
        }
    }

    var text: String { output.withLock { String(decoding: $0, as: UTF8.self) } }

    func clear() { output.withLock { $0.removeAll() } }

    func type(_ bytes: [UInt8]) {
        _ = bytes.withUnsafeBytes { write(master, $0.baseAddress, bytes.count) }
    }

    func resize(rows: UInt16, columns: UInt16) {
        var size = winsize(ws_row: rows, ws_col: columns, ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(master, TIOCSWINSZ, &size)
    }

    /// The pane's line discipline as the CLI left it.
    var isCanonical: Bool {
        var settings = termios()
        tcgetattr(master, &settings)
        return settings.c_lflag & tcflag_t(ICANON) != 0
    }

    func waitFor(_ text: String, seconds: Double = 5) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if self.text.contains(text) { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    /// The CLI's wait status once it changes (`WUNTRACED` also reports a stop), or nil after `seconds`.
    func waitStatus(stops: Bool = false, seconds: Double = 5) async -> Int32? {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            var status: Int32 = 0
            if waitpid(pid, &status, WNOHANG | (stops ? WUNTRACED : 0)) == pid { return status }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return nil
    }

    func close() {
        kill(pid, SIGKILL)
        var status: Int32 = 0
        waitpid(pid, &status, 0)
        Darwin.close(master)
    }
}

/// `<sys/wait.h>`'s macros, which Swift does not import.
enum WaitStatus {
    static func isSignaled(_ status: Int32) -> Bool { status & 0x7F != 0 && status & 0x7F != 0x7F }
    static func signal(_ status: Int32) -> Int32 { status & 0x7F }
    static func isStopped(_ status: Int32) -> Bool { status & 0xFF == 0x7F }
}
