import Darwin
import Foundation
import SmaltiCore

/// The child of `smalti run` with its output filtered (spec F11): a terminal of its own when the pane is a terminal
/// (stdin and stdout), pipes otherwise, and stderr on its own pipe when it is not the terminal. One `poll` loop moves
/// keys to the child, output to the pane through the maskers, and signals to where they belong.
final class FilteredRun {
    struct Outcome {
        let status: Int32
        let replacements: Int
    }

    private let terminal: PseudoTerminal?
    private let mode: TerminalMode?
    private let relay = SignalRelay()
    private var pumps: [OutputPump] = []
    private var pid: pid_t = 0
    private var isStdinOpen: Bool
    private var ended: Int32?
    /// When ⌃Z (or SIGTSTP) asked the child to stop. The child leads its own session, so for the kernel its group
    /// is orphaned and a SIGTSTP it does not handle is dropped; if it has not stopped after `suspendGrace`, it gets
    /// SIGSTOP, as a shell's job control would stop it.
    private var suspendRequestedAt: ContinuousClock.Instant?
    private static let suspendGrace: Duration = .milliseconds(100)

    init(patterns: [MaskPattern]) {
        self.patterns = patterns
        let usesTerminal = isatty(STDIN_FILENO) == 1 && isatty(STDOUT_FILENO) == 1
        terminal = usesTerminal ? PseudoTerminal.open(sizedLike: STDOUT_FILENO) : nil
        mode = terminal == nil ? nil : TerminalMode(fd: STDIN_FILENO)
        isStdinOpen = terminal != nil
        if let terminal {
            pumps.append(OutputPump(source: terminal.master, destination: STDOUT_FILENO, patterns: patterns))
        }
    }

    private let patterns: [MaskPattern]

    /// Starts the child; the pane stays as it was if it cannot start.
    func start(_ argv: [String], environment: EnvironmentBlock) throws(SpawnFailure) {
        var closeAfter: [Int32] = []
        let stdio: ChildStdio
        if let terminal {
            let errors = isatty(STDERR_FILENO) == 1 ? nil : pipeTo(STDERR_FILENO)
            closeAfter += errors.map { [$0] } ?? []
            stdio = .terminal(slave: terminal.slave, stderr: errors)
        } else {
            let output = pipeTo(STDOUT_FILENO)
            let errors = pipeTo(STDERR_FILENO)
            closeAfter += [output, errors]
            stdio = .pipes(stdout: output, stderr: errors)
        }
        defer {
            for fd in closeAfter { close(fd) }
            terminal?.releaseSlave()
        }
        mode?.enterRaw()
        do {
            pid = try ChildProcess.spawn(argv, environment: environment, stdio: stdio)
        } catch {
            mode?.restore()
            throw error
        }
    }

    /// Runs until the child has ended and its output is drained; the pane's terminal is restored.
    func wait() -> Outcome {
        while ended == nil || hasPendingOutput() {
            step(timeout: ended == nil ? 250 : 50)
        }
        for index in pumps.indices { pumps[index].finish() }
        mode?.restore()
        return Outcome(status: ended ?? 0, replacements: pumps.reduce(0) { $0 + $1.replacements })
    }

    /// After the child ended: anything more arriving within the timeout?
    private var drained = false

    private func hasPendingOutput() -> Bool {
        guard !drained, pumps.contains(where: \.isOpen) else { return false }
        return true
    }

    private func step(timeout milliseconds: Int32) {
        var targets = [pollfd(fd: relay.readEnd, events: Int16(POLLIN), revents: 0)]
        if isStdinOpen, terminal != nil { targets.append(pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)) }
        let open = pumps.indices.filter { pumps[$0].isOpen }
        targets += open.map { pollfd(fd: pumps[$0].source, events: Int16(POLLIN), revents: 0) }
        let now = ContinuousClock.now
        let release =
            (pumps.compactMap(\.releaseAt) + [suspendRequestedAt.map { $0 + Self.suspendGrace }].compactMap { $0 })
            .min()
        let wait = release.map { max(0, Int32(($0 - now).components.attoseconds / 1_000_000_000_000_000)) }
        let ready = poll(&targets, nfds_t(targets.count), min(wait ?? milliseconds, milliseconds))
        var hadOutput = false
        for target in targets where target.revents != 0 {
            if target.fd == relay.readEnd {
                relay.drain().forEach(handle)
            } else if target.fd == STDIN_FILENO {
                forwardKeys()
            } else if let index = pumps.firstIndex(where: { $0.source == target.fd && $0.isOpen }) {
                pumps[index].pump()
                hadOutput = true
            }
        }
        for index in pumps.indices { pumps[index].releaseIfDue(.now) }
        reap()
        stopIfSuspendIgnored()
        if ended != nil, ready <= 0 || !hadOutput { drained = true }
    }

    private func forwardKeys() {
        guard let terminal else { return }
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = read(STDIN_FILENO, &buffer, buffer.count)
        guard count > 0 else {
            isStdinOpen = false
            return
        }
        let keys = Array(buffer.prefix(count))
        OutputPump.writeAll(keys, to: terminal.master)
        if let suspend = terminal.suspendKey, keys.contains(suspend) { suspendRequestedAt = .now }
    }

    private func requestSuspend() {
        kill(-pid, SIGTSTP)
        suspendRequestedAt = .now
    }

    private func stopIfSuspendIgnored() {
        guard let requested = suspendRequestedAt, ended == nil, ContinuousClock.now >= requested + Self.suspendGrace
        else { return }
        suspendRequestedAt = nil
        kill(-pid, SIGSTOP)
    }

    private func handle(_ number: Int32) {
        switch number {
        case SIGCHLD: reap()
        case SIGWINCH: terminal?.copySize(from: STDOUT_FILENO)
        case SIGCONT: resumeChild()
        case SIGTSTP where terminal == nil: stopSelf()
        case SIGTSTP: requestSuspend()
        case SIGINT, SIGQUIT:
            // Without a terminal of its own the child shares the pane's process group and got these already.
            if terminal != nil { kill(-pid, number) }
        default: kill(terminal == nil ? pid : -pid, number)
        }
    }

    private func reap() {
        guard ended == nil, pid > 0 else { return }
        var status: Int32 = 0
        while waitpid(pid, &status, WNOHANG | WUNTRACED) == pid {
            if WaitStatus.isStopped(status) {
                suspendRequestedAt = nil
                if terminal != nil { stopSelf() }
            } else {
                ended = status
                return
            }
        }
    }

    /// ⌃Z in the child's terminal stopped it: the pane gets its terminal back and `smalti run` stops too, as a
    /// shell job would; `fg` (SIGCONT) undoes both.
    private func stopSelf() {
        mode?.restore()
        kill(getpid(), SIGSTOP)
        resumeChild()
    }

    private func resumeChild() {
        mode?.enterRaw()
        terminal?.copySize(from: STDOUT_FILENO)
        kill(terminal == nil ? pid : -pid, SIGCONT)
    }

    private func pipeTo(_ destination: Int32) -> Int32 {
        var ends: [Int32] = [-1, -1]
        pipe(&ends)
        _ = fcntl(ends[0], F_SETFD, FD_CLOEXEC)
        pumps.append(OutputPump(source: ends[0], destination: destination, patterns: patterns))
        return ends[1]
    }
}
