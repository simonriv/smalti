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
