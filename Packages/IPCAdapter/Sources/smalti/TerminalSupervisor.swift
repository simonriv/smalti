import Darwin

/// The first process in the child's own terminal (spec F11, review 1 I3): `smalti __attach-terminal <program…>`.
///
/// It leads the terminal's session and runs the program in a process group of its own, made the terminal's
/// foreground. The program's group then has a parent in the same session, so it is not orphaned and a SIGTSTP
/// stops it as in a shell, also when a raw-mode program (vim, less) sends it to itself after reading ⌃Z. When the
/// program stops, the supervisor stops too, so `smalti run` sees the job stop; on SIGCONT it continues the program.
/// Signals relayed by `smalti run` go to the program's group; its exit (code or signal) becomes the supervisor's.
enum TerminalSupervisor {
    /// Internal second step: waits until its group owns the terminal, then becomes the program.
    static let foreground = "__foreground"
    static let relayed: [Int32] = [SIGINT, SIGTERM, SIGHUP, SIGQUIT, SIGTSTP, SIGUSR1, SIGUSR2]

    /// Safe: written once, before any relayed signal can arrive, and only read by the signal handlers.
    nonisolated(unsafe) private static var programGroup: pid_t = 0

    static func supervise(_ argv: [String], fail: (SpawnFailure) -> Never) -> Never {
        let terminal = terminalDescriptor()
        _ = ioctl(terminal, TIOCSCTTY, 0)
        signal(SIGTTOU, SIG_IGN)
        let program: pid_t
        do {
            program = try ChildProcess.spawnInOwnGroup([ChildProcess.executablePath(), foreground] + argv)
        } catch {
            fail(error)
        }
        programGroup = program
        _ = tcsetpgrp(terminal, program)
        for number in relayed { signal(number) { kill(-TerminalSupervisor.programGroup, $0) } }
        var status: Int32 = 0
        while true {
            guard waitpid(program, &status, WUNTRACED) == program else {
                if errno == EINTR { continue }
                exit(126)
            }
            guard WaitStatus.isStopped(status) else { break }
            kill(getpid(), SIGSTOP)
            _ = tcsetpgrp(terminal, program)
            kill(-program, SIGCONT)
        }
        guard WaitStatus.isSignaled(status) else { exit(WaitStatus.exitCode(status)) }
        let number = WaitStatus.signal(status)
        signal(number, SIG_DFL)
        kill(getpid(), number)
        exit(128 + number)
    }

    /// The program's side: it starts in its own group, which the supervisor then makes the foreground; reading the
    /// terminal before that would stop it (SIGTTIN). Waits at most two seconds.
    static func waitForTheTerminal() {
        let terminal = terminalDescriptor()
        for _ in 0..<2_000 where tcgetpgrp(terminal) != getpgrp() {
            usleep(1_000)
        }
    }

    /// The first of stdin, stdout and stderr that is the terminal (stdin is a pipe in `cat x | smalti run …`).
    private static func terminalDescriptor() -> Int32 {
        [STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO].first { isatty($0) == 1 } ?? STDIN_FILENO
    }
}
