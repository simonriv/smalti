import Darwin
import Dispatch

/// The signals `smalti run` handles while the child runs, turned into bytes on a pipe so the main loop's `poll`
/// wakes for them. The ones whose default would kill or stop the CLI are ignored first (the child gets them back
/// at their default, see `ChildProcess.resetSignals`). SIGCHLD, SIGWINCH and SIGCONT get an empty handler: with
/// their default (ignore) the kernel may drop them before the dispatch source sees them; a caught signal goes back
/// to its default in the child on exec, and SIGCHLD keeps its zombies for `waitpid`.
final class SignalRelay {
    static let handled: [Int32] = [SIGINT, SIGTERM, SIGHUP, SIGQUIT, SIGTSTP, SIGUSR1, SIGUSR2]
    static let observed: [Int32] = [SIGCHLD, SIGWINCH, SIGCONT]

    let readEnd: Int32
    private let writeEnd: Int32
    private var sources: [any DispatchSourceSignal] = []
    private let queue = DispatchQueue(label: "dev.simonriv.smalti.run.signals")

    init() {
        var ends: [Int32] = [-1, -1]
        pipe(&ends)
        readEnd = ends[0]
        writeEnd = ends[1]
        for end in ends {
            _ = fcntl(end, F_SETFL, fcntl(end, F_GETFL) | O_NONBLOCK)
            _ = fcntl(end, F_SETFD, FD_CLOEXEC)
        }
        signal(SIGPIPE, SIG_IGN)
        signal(SIGTTOU, SIG_IGN)
        for number in Self.handled { signal(number, SIG_IGN) }
        for number in Self.observed { signal(number) { _ in } }
        let writeEnd = writeEnd
        for number in Self.handled + Self.observed {
            let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
            source.setEventHandler {
                var byte = UInt8(truncatingIfNeeded: number)
                _ = write(writeEnd, &byte, 1)
            }
            source.resume()
            sources.append(source)
        }
    }

    /// The signals that arrived since the last call.
    func drain() -> [Int32] {
        var buffer = [UInt8](repeating: 0, count: 64)
        let count = read(readEnd, &buffer, buffer.count)
        return count > 0 ? buffer.prefix(count).map(Int32.init) : []
    }

    /// Back to the default for `number`, to die of it like the child did.
    static func reraise(_ number: Int32) -> Never {
        signal(number, SIG_DFL)
        var set = sigset_t()
        sigemptyset(&set)
        sigaddset(&set, number)
        sigprocmask(SIG_UNBLOCK, &set, nil)
        kill(getpid(), number)
        exit(128 + number)
    }
}
