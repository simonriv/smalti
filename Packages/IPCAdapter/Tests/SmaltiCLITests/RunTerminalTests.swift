import Darwin
import Foundation
import SmaltiCore
import Testing

/// Spec F11 (C5): `smalti run` inside a pane: the child gets a terminal of its own, sized like the pane, and the
/// keys that send signals, ⌃C and ⌃Z, behave as in a shell.
@MainActor
@Suite("Run in a terminal", .serialized)
struct RunTerminalTests {
    private let folder: URL

    init() throws {
        folder = try RunHarness.temporaryDirectory()
    }

    private func app() throws -> FakeVaultApp {
        try FakeVaultApp(in: folder) { info in .success(info.references.mapValues { _ in Array("tok-123456".utf8) }) }
    }

    private func panel(_ script: String, _ app: FakeVaultApp) throws -> Panel {
        try Panel(
            ["/bin/sh", "-c", script],
            environment: ["SMALTI_SOCKET": app.socket, "DB": "smalti://default/DB"], in: folder)
    }

    @Test func theChildHasATerminalTheSizeOfThePane() async throws {
        let app = try app()
        defer { app.stop() }
        let panel = try panel("[ -t 0 ] && [ -t 1 ] && echo tty-yes; stty size; echo \"$DB\"", app)
        defer { panel.close() }

        _ = await panel.waitStatus()

        #expect(panel.text.contains("tty-yes"))
        #expect(panel.text.contains("30 100"), "\(panel.text.debugDescription)")
        #expect(panel.text.contains("smalti://default/DB"))
        #expect(!panel.text.contains("tok-123456"))
    }

    /// Not a shell: `sh` takes its controlling terminal by itself, `python3` (like `node` or `npm`) does not.
    @Test func aChildThatIsNotAShellStillGetsItsTerminal() async throws {
        let app = try app()
        defer { app.stop() }
        let script = "import os; print('fg', os.tcgetpgrp(0) == os.getpgrp(), flush=True)"
        let panel = try Panel(
            ["/usr/bin/python3", "-I", "-c", script],
            environment: ["SMALTI_SOCKET": app.socket, "DB": "smalti://default/DB"], in: folder)
        defer { panel.close() }

        _ = await panel.waitStatus()

        #expect(panel.text.contains("fg True"), "\(panel.text.debugDescription)")
    }

    @Test func resizingThePaneReachesTheChild() async throws {
        let app = try app()
        defer { app.stop() }
        let panel = try panel("trap 'stty size' WINCH; echo ready; while :; do sleep 0.05; done", app)
        defer { panel.close() }
        #expect(await panel.waitFor("ready"))

        panel.resize(rows: 40, columns: 120)

        #expect(await panel.waitFor("40 120"), "\(panel.text.debugDescription)")
    }

    @Test func controlCInterruptsTheChildAndTheCLIDiesOfIt() async throws {
        let app = try app()
        defer { app.stop() }
        let panel = try panel("echo ready; exec sleep 30", app)
        defer { panel.close() }
        #expect(await panel.waitFor("ready"))

        panel.type([0x03])

        let status = try #require(await panel.waitStatus())
        #expect(WaitStatus.isSignaled(status))
        #expect(WaitStatus.signal(status) == SIGINT)
        #expect(panel.isCanonical)
    }

    /// Review 1 (I3): a raw-mode program (vim, less) reads ⌃Z itself, restores the terminal and stops itself
    /// with SIGTSTP; the job must stop and resume like in a shell.
    @Test func aRawModeProgramThatSuspendsItselfStops() async throws {
        let app = try app()
        defer { app.stop() }
        let script = """
            import os, sys, tty, termios, signal
            old = termios.tcgetattr(0)
            tty.setraw(0)
            os.write(1, b'ready\\r\\n')
            os.read(0, 1)
            termios.tcsetattr(0, termios.TCSADRAIN, old)
            os.kill(os.getpid(), signal.SIGTSTP)
            print('resumed', flush=True)
            """
        let panel = try Panel(
            ["/usr/bin/python3", "-I", "-c", script],
            environment: ["SMALTI_SOCKET": app.socket, "DB": "smalti://default/DB"], in: folder)
        defer { panel.close() }
        #expect(await panel.waitFor("ready"))

        panel.type([0x1A])

        let stopped = try #require(await panel.waitStatus(stops: true))
        #expect(WaitStatus.isStopped(stopped))
        kill(panel.pid, SIGCONT)
        #expect(await panel.waitFor("resumed"))
    }

    /// Review 1 (M8): stdin from a pipe, stdout the pane: the child still writes to a terminal.
    @Test func aPipedStdinStillGivesTheChildATerminalForItsOutput() async throws {
        let app = try app()
        defer { app.stop() }
        let panel = try Panel(
            shell: "echo piped | \"$SMALTI_CLI\" run -- /bin/sh -c '[ -t 1 ] && echo out-tty; cat'",
            environment: ["SMALTI_SOCKET": app.socket, "DB": "smalti://default/DB"], in: folder)
        defer { panel.close() }

        _ = await panel.waitStatus()

        #expect(panel.text.contains("out-tty"), "\(panel.text.debugDescription)")
        #expect(panel.text.contains("piped"))
    }

    /// Review 1 (M10): keys typed while Touch ID is up reach the child.
    @Test func keysTypedWhileTheVaultOpensAreKept() async throws {
        let app = try FakeVaultApp(in: folder, delay: .milliseconds(600)) { info in
            .success(info.references.mapValues { _ in Array("tok-123456".utf8) })
        }
        defer { app.stop() }
        let panel = try panel("read line; echo got:$line", app)
        defer { panel.close() }

        panel.type(Array("early\r".utf8))

        #expect(await panel.waitFor("got:early"), "\(panel.text.debugDescription)")
    }

    @Test func controlZSuspendsAndContinueResumes() async throws {
        let app = try app()
        defer { app.stop() }
        let panel = try panel("echo ready; while :; do echo tick; sleep 0.1; done", app)
        defer { panel.close() }
        #expect(await panel.waitFor("ready"))
        #expect(!panel.isCanonical)

        panel.type([0x1A])

        let stopped = try #require(await panel.waitStatus(stops: true))
        #expect(WaitStatus.isStopped(stopped))
        #expect(panel.isCanonical)
        panel.clear()
        kill(panel.pid, SIGCONT)
        #expect(await panel.waitFor("tick"))
        #expect(!panel.isCanonical)
    }
}
