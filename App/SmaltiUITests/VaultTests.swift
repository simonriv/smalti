import AppKit
import XCTest

/// F11 (C3, C7): `smalti run` from a pane gets its values from the app's vault, with a software key and a fixed
/// "Touch ID" answer (`-SmaltiVaultSoftwareKey`, `-SmaltiVaultAuthorize`) in a temporary vault seeded at launch.
/// Never the real vault nor Touch ID.
final class VaultTests: SmaltiUITestCase {
    override var launchesAtSetUp: Bool { false }

    private static let value = "tok-0123456789"
    private var project: URL!  // Created per test in `launchSmalti`.

    private func launchSmalti(_ extra: [String] = [], seed more: [String: [String: [String: String]]] = [:]) throws {
        // The integrated shell reports its folder (OSC 7): the panel follows the pane into the project.
        let fresh = XCUIApplication.isolatedSmaltiWithIntegration()
        let folder = fresh.configFile.deletingLastPathComponent()
        project = folder.appending(path: "project ñ")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try Data("KEY=smalti://default/KEY\n".utf8).write(to: project.appending(path: ".env"))
        let real = (project.path(percentEncoded: false) as NSString).resolvingSymlinksInPath
        let seed = folder.appending(path: "vault-seed.json")
        let all = more.merging([real: ["default": ["KEY": Self.value]]]) { first, _ in first }
        try JSONSerialization.data(withJSONObject: all).write(to: seed)
        fresh.launchArguments +=
            [
                "-SmaltiVaultRoot", folder.appending(path: "vault").path(percentEncoded: false),
                "-SmaltiVaultSoftwareKey", "YES", "-SmaltiVaultSeed", seed.path(percentEncoded: false),
            ] + extra
        launch(fresh)
    }

    /// The pane moves into the project, then ⇧⌘B opens the panel and ↵ opens the vault ("Touch ID" says yes).
    private func openPanel() {
        enterProject()
        app.typeKey("b", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.element("smalti.vault").waitForExistence(timeout: 5))
        XCTAssertTrue(app.element("smalti.vault.message.title").waitForExistence(timeout: 5), "locked view")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.element("smalti.vault.secret.smalti://default/KEY").waitForExistence(timeout: 10))
    }

    private func enterProject() {
        app.run(#"cd "\#(project.path(percentEncoded: false))""#)
    }

    private func type(inField text: String) {
        XCTAssertTrue(app.element("smalti.vault.field").waitForExistence(timeout: 5))
        app.typeText(text)
        app.typeKey(.return, modifierFlags: [])
    }

    private func waitForNotice(_ text: String) {
        let notice = app.element("smalti.vault.notice")
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", text), object: notice)
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 10), .completed, "\(notice.value ?? "")")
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

    // MARK: - Panel (T12)

    func testPanelAddChangeDelete() throws {
        try launchSmalti()
        openPanel()

        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        type(inField: "NEW_TOKEN")
        type(inField: "first-123456")
        waitForNotice("NEW_TOKEN guardado")
        let row = app.element("smalti.vault.secret.smalti://default/NEW_TOKEN")
        XCTAssertTrue(row.waitForExistence(timeout: 5))

        app.typeKey(.return, modifierFlags: [])
        type(inField: "second-123456")
        waitForNotice("NEW_TOKEN guardado")
        app.typeKey(.escape, modifierFlags: [])
        try Data("NEW_TOKEN=smalti://default/NEW_TOKEN\n".utf8).write(to: project.appending(path: ".env"))
        let checked = run(#"sh -c 'test "$NEW_TOKEN" = second-123456 && echo changed'"#, name: "changed")
        waitFor(checked, toContain: "exit=0")
        XCTAssertTrue(contents(checked).contains("changed"), contents(checked))

        app.typeKey("b", modifierFlags: [.command, .shift])
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.delete, modifierFlags: .command)
        waitForNotice("⌘⌫ otra vez para borrar NEW_TOKEN")
        XCTAssertTrue(row.exists, "one ⌘⌫ only asks")
        app.typeKey(.delete, modifierFlags: .command)
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
    }

    func testRevealHidesAfterTimeout() throws {
        try launchSmalti()
        openPanel()

        app.typeKey(.space, modifierFlags: [])

        let value = app.element("smalti.vault.value")
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", Self.value), object: value)
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 10), .completed)
        XCTAssertTrue(app.element("smalti.vault.hides").exists)
        let hidden = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "••••••••••••"), object: value)
        XCTAssertEqual(XCTWaiter().wait(for: [hidden], timeout: 14), .completed)
        XCTAssertFalse(app.element("smalti.vault.hides").exists)
    }

    func testAuditShowsNamesOnly() throws {
        try launchSmalti()
        enterProject()
        let out = run("printenv KEY", name: "audited")
        waitFor(out, toContain: "exit=0")

        app.typeKey("b", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.element("smalti.vault").waitForExistence(timeout: 5))
        app.typeKey(.tab, modifierFlags: [])

        let names = app.element("smalti.vault.audit.names")
        XCTAssertTrue(names.waitForExistence(timeout: 5))
        XCTAssertEqual(names.value as? String, "default/KEY")
        let leaked = app.descendants(matching: .any).matching(
            NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", Self.value, Self.value))
        XCTAssertEqual(leaked.count, 0, "a value reached the audit")
    }

    func testReassignMissingProject() throws {
        let gone = FileManager.default.temporaryDirectory.appending(path: "smalti-gone-\(UUID().uuidString)")
        try launchSmalti(seed: [gone.path(percentEncoded: false): ["default": ["NEW_TOKEN": "moved-123456"]]])
        openPanel()
        XCTAssertTrue(app.element("smalti.vault.missing").waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])

        openPalette()
        app.typeText("reasignar")
        app.typeKey(.return, modifierFlags: [])

        XCTAssertTrue(app.element("smalti.vault.secret.smalti://default/NEW_TOKEN").waitForExistence(timeout: 10))
        XCTAssertTrue(app.element("smalti.vault.missing").waitForNonExistence(timeout: 5))
    }

    func testPaletteOpensAndClosesTheVault() throws {
        try launchSmalti()
        openPanel()
        app.typeKey(.escape, modifierFlags: [])

        openPalette()
        app.typeText("cerrarelba")
        XCTAssertTrue(app.staticTexts["Cerrar el baúl"].waitForExistence(timeout: 5))
        app.typeKey(.return, modifierFlags: [])
        app.typeKey("b", modifierFlags: [.command, .shift])

        let status = app.element("smalti.vault.status")
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertEqual(status.value as? String, "Cerrado")
    }

    func testCopyLeavesTheClipboardAfterThirtySeconds() throws {
        try launchSmalti()
        openPanel()

        app.typeKey("c", modifierFlags: .command)

        waitForNotice("Copiado · se borra en 30 s")
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), Self.value)
        let cleared = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in NSPasteboard.general.string(forType: .string) == nil }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [cleared], timeout: 35), .completed)
    }
}
