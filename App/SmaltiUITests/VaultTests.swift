import XCTest

/// F11 (C3, C7): `smalti run` from a pane gets its values from the app's vault, with a software key and a fixed
/// "Touch ID" answer (`-SmaltiVaultSoftwareKey`, `-SmaltiVaultAuthorize`) in a temporary vault seeded at launch.
/// Never the real vault nor Touch ID.
final class VaultTests: SmaltiUITestCase {
    override var launchesAtSetUp: Bool { false }

    private static let value = "tok-0123456789"
    private var project: URL!  // Created per test in `launchSmalti`.

    private func launchSmalti(_ extra: [String] = []) throws {
        let fresh = XCUIApplication.isolatedSmalti()
        let folder = fresh.configFile.deletingLastPathComponent()
        project = folder.appending(path: "project ñ")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try Data("KEY=smalti://default/KEY\n".utf8).write(to: project.appending(path: ".env"))
        let real = (project.path(percentEncoded: false) as NSString).resolvingSymlinksInPath
        let seed = folder.appending(path: "vault-seed.json")
        try JSONSerialization.data(withJSONObject: [real: ["default": ["KEY": Self.value]]]).write(to: seed)
        fresh.launchArguments +=
            [
                "-SmaltiVaultRoot", folder.appending(path: "vault").path(percentEncoded: false),
                "-SmaltiVaultSoftwareKey", "YES", "-SmaltiVaultSeed", seed.path(percentEncoded: false),
            ] + extra
        launch(fresh)
    }

    /// Runs `smalti run -- <command>` in the project, its output and exit status into `out`.
    @discardableResult
    private func run(_ command: String, name: String) -> URL {
        let out = outputFile.appendingPathExtension(name)
        let (folder, file) = (project.path(percentEncoded: false), out.path(percentEncoded: false))
        app.run(
            #"( cd "\#(folder)" && "$SMALTI_CLI" run -- \#(command) > "\#(file)" 2>&1; echo "exit=$?" >> "\#(file)" ) &!"#
        )
        return out
    }

    private func contents(_ file: URL) -> String {
        (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    }

    private func waitFor(_ file: URL, toContain text: String, timeout: TimeInterval = 15) {
        let done = XCTNSPredicateExpectation(
            predicate: NSPredicate { [self] _, _ in contents(file).contains(text) }, object: nil)
        XCTAssertEqual(
            XCTWaiter().wait(for: [done], timeout: timeout), .completed, "\(file.lastPathComponent): \(contents(file))")
    }

    func testRunInjectsAndMasks() throws {
        try launchSmalti()

        let shown = run("printenv KEY", name: "shown")
        waitFor(shown, toContain: "exit=0")
        XCTAssertTrue(contents(shown).contains("smalti://default/KEY"), contents(shown))
        XCTAssertFalse(contents(shown).contains(Self.value), "the value reached the output")

        let checked = run(#"sh -c 'test "$KEY" = "\#(Self.value)" && echo ok'"#, name: "checked")
        waitFor(checked, toContain: "exit=0")
        XCTAssertTrue(contents(checked).contains("ok"), contents(checked))
    }

    func testThePaneShowsTheLockWhileTheRunLives() throws {
        try launchSmalti()

        let out = run("sleep 4", name: "sleep")

        XCTAssertTrue(app.element("smalti.paneVaultRun").waitForExistence(timeout: 10))
        waitFor(out, toContain: "exit=0")
        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: app.element("smalti.paneVaultRun"))
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed)
    }

    func testCancelledTouchIDExits77() throws {
        try launchSmalti(["-SmaltiVaultAuthorize", "no"])

        let out = run("printenv KEY", name: "cancelled")

        waitFor(out, toContain: "exit=77")
        XCTAssertTrue(contents(out).contains("se canceló Touch ID"), contents(out))
        XCTAssertFalse(contents(out).contains(Self.value))
    }

    func testLockClosesVault() throws {
        try launchSmalti(["-SmaltiScreenLocked", "YES"])

        let out = run("printenv KEY", name: "locked")

        waitFor(out, toContain: "exit=77")
        XCTAssertTrue(contents(out).contains("la pantalla está bloqueada"), contents(out))
    }
}
