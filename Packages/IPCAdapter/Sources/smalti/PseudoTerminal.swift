import Darwin

/// The child's own terminal (spec F11): `smalti run` sits between it and the pane so it can filter what it prints.
struct PseudoTerminal {
    let master: Int32
    let slave: String
    /// Held until the child has opened the slave by name: macOS resets a terminal (its size too) when its last slave
    /// descriptor closes.
    let heldSlave: Int32

    /// A new pair sized like `fd`'s terminal. The slave is opened again by the child, by name, so it becomes its
    /// controlling terminal; after `releaseSlave()` this process keeps only the master, which then reads the end of
    /// the stream when the child and its descendants close the terminal.
    static func open(sizedLike fd: Int32) -> PseudoTerminal? {
        // Never `openpty`: it opens the slave without O_NOCTTY, and `smalti run` (a session leader in a pane) would
        // take it as its controlling terminal and lose the pane's.
        let master = posix_openpt(O_RDWR | O_NOCTTY)
        guard master >= 0 else { return nil }
        guard grantpt(master) == 0, unlockpt(master) == 0, let name = ptsname(master) else {
            close(master)
            return nil
        }
        let path = String(cString: name)
        let slave = Darwin.open(path, O_RDWR | O_NOCTTY)
        guard slave >= 0 else {
            close(master)
            return nil
        }
        var size = TerminalMode.size(of: fd)
        _ = ioctl(slave, TIOCSWINSZ, &size)
        _ = fcntl(master, F_SETFD, FD_CLOEXEC)
        _ = fcntl(slave, F_SETFD, FD_CLOEXEC)
        return PseudoTerminal(master: master, slave: path, heldSlave: slave)
    }

    func releaseSlave() {
        close(heldSlave)
    }

    func copySize(from fd: Int32) {
        var size = TerminalMode.size(of: fd)
        _ = ioctl(master, TIOCSWINSZ, &size)
    }
}

/// The pane's terminal while the child runs: raw, so ⌃C and ⌃Z reach the child's terminal as bytes; restored before
/// `smalti run` stops, exits or dies.
final class TerminalMode {
    private let fd: Int32
    private var original = termios()
    private var isRaw = false

    /// Only the output side when the pane's terminal is not where the keys come from (stdin is a pipe): the
    /// child's terminal already turned \n into \r\n, and ⌃C in the pane still signals as before.
    private let isOutputOnly: Bool

    init(fd: Int32, isOutputOnly: Bool) {
        self.fd = fd
        self.isOutputOnly = isOutputOnly
        tcgetattr(fd, &original)
    }

    /// `TCSADRAIN`, never `TCSAFLUSH`: keys typed while Touch ID was up stay for the child (review 1, M10).
    func enterRaw() {
        var raw = original
        if isOutputOnly {
            raw.c_oflag &= ~tcflag_t(OPOST)
        } else {
            // Output too: the child's terminal already turned \n into \r\n.
            cfmakeraw(&raw)
        }
        isRaw = tcsetattr(fd, TCSADRAIN, &raw) == 0
    }

    func restore() {
        guard isRaw else { return }
        tcsetattr(fd, TCSADRAIN, &original)
        isRaw = false
    }

    static func size(of fd: Int32) -> winsize {
        var size = winsize()
        if ioctl(fd, TIOCGWINSZ, &size) != 0 || size.ws_row == 0 {
            size = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        }
        return size
    }
}
