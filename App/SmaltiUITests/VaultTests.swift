import AppKit
import XCTest

/// F11 (C3, C7): `smalti run` from a pane gets its values from the app's vault, with a software key and a fixed
/// "Touch ID" answer (`-SmaltiVaultSoftwareKey`, `-SmaltiVaultAuthorize`) in a temporary vault seeded at launch.
/// Never the real vault nor Touch ID.
final class VaultTests: SmaltiUITestCase {
    override var launchesAtSetUp: Bool { false }

    private static let value = "tok-0123456789"
    private var project: URL!  // Created per test in `launchSmalti`.
    /// The interface language of the next `launchSmalti` (captures in both).
    private var language = "es"

    private func launchSmalti(
        _ extra: [String] = [], seed more: [String: [String: [String: String]]] = [:], config: String? = nil
    ) throws {
        // The integrated shell reports its folder (OSC 7): the panel follows the pane into the project.
        let fresh = XCUIApplication.isolatedSmaltiWithIntegration(language: language)
        if let config { fresh.writeConfig(config) }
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
        // Review 2 (I5): clipboard managers skip it (nspasteboard.org).
        let types = NSPasteboard.general.types ?? []
        XCTAssertTrue(types.contains(.init("org.nspasteboard.ConcealedType")), "\(types)")
        XCTAssertTrue(types.contains(.init("org.nspasteboard.TransientType")), "\(types)")
        let cleared = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in NSPasteboard.general.string(forType: .string) == nil }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [cleared], timeout: 35), .completed)
    }

    // MARK: - Migration (T13)

    /// C1's six shapes: a Postgres URL with a password, a token, JSON on one line, a value with quotes and `#`, a
    /// quoted multi-line value and a short one (4 bytes: stored, but it cannot be masked).
    private static let migrated = [
        "DATABASE_URL": "postgres://app:s3cr3t-pass@db.internal:5432/app",
        "STRIPE_SECRET_KEY": "sk_test_51HxYzAbCdEfGhIjKl",
        "GOOGLE_SERVICE_ACCOUNT": #"{"type":"service_account","private_key_id":"9f8e7d6c5b4a"}"#,
        "SESSION_SECRET": #"pa"ss#word-0123"#,
        "TLS_KEY": "-----BEGIN KEY-----\nMIIBkeyline0123456789\n-----END KEY-----",
        "PIN": "4821",
    ]

    private func writeEnvToMigrate() throws {
        let text = #"""
            # acme
            DATABASE_URL="postgres://app:s3cr3t-pass@db.internal:5432/app"
            STRIPE_SECRET_KEY=sk_test_51HxYzAbCdEfGhIjKl
            GOOGLE_SERVICE_ACCOUNT='{"type":"service_account","private_key_id":"9f8e7d6c5b4a"}'
            SESSION_SECRET="pa\"ss#word-0123" # quotes and a hash
            TLS_KEY="-----BEGIN KEY-----
            MIIBkeyline0123456789
            -----END KEY-----"
            PIN=4821
            POOL_URL="${DATABASE_URL}?pool=5"

            """#
        try Data(text.utf8).write(to: project.appending(path: ".env"))
    }

    /// ⌘K «Migrar .env al baúl» on the focused pane's checkout, then the card.
    private func openMigration() {
        enterProject()
        openPalette()
        app.typeText("migrar.envalba")
        XCTAssertTrue(paletteRow("Migrar .env al baúl —").waitForExistence(timeout: 5))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.element("smalti.vault.migration").waitForExistence(timeout: 10))
    }

    /// A palette row reads «title — subtitle».
    private func paletteRow(_ prefix: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH %@", prefix)).firstMatch
    }

    private func waitForStatus(containing text: String) {
        let status = app.element("smalti.statusBar")
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", text), object: status)
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 10), .completed, "\(status.value ?? "")")
    }

    /// Every file under `folder` whose bytes hold a value or one of its encodings.
    private func leaks(in folder: URL) -> [String] {
        let needles = Self.migrated.values.filter { $0.count >= 8 }.flatMap { value in
            [
                value, Data(value.utf8).base64EncodedString(),
                value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value,
            ]
        }.map { Data($0.utf8) }
        let files =
            FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL } ?? []
        return files.compactMap { file in
            guard var data = try? Data(contentsOf: file) else { return nil }
            // The saved scrollback is LZFSE: search what it holds, not its compressed bytes.
            if file.pathExtension == "lzfse", let plain = try? (data as NSData).decompressed(using: .lzfse) {
                data = plain as Data
            }
            return needles.contains { data.range(of: $0) != nil } ? file.lastPathComponent : nil
        }
    }

    /// C1: after migrating, no value is in the project, the vault root, Smalti's state (audit, saved scrollback) or
    /// the exported logs: the whole temporary folder is searched for each value and its encodings.
    func testMigrateLeavesNoValueOnDisk() throws {
        let downloads = try launchSmaltiExportingLogs()
        try writeEnvToMigrate()
        openMigration()
        XCTAssertTrue(app.element("smalti.vault.migration.note").exists, "PIN is too short")

        app.typeKey(.return, modifierFlags: [])

        waitForStatus(containing: "6 secretos de .env están en el baúl")
        let env = contents(project.appending(path: ".env"))
        XCTAssertTrue(env.contains("DATABASE_URL=smalti://default/DATABASE_URL\n"), env)
        XCTAssertTrue(env.contains("TLS_KEY=smalti://default/TLS_KEY\n"), env)
        XCTAssertTrue(env.contains("POOL_URL=\"${DATABASE_URL}?pool=5\""), env)
        XCTAssertTrue(env.contains("PIN=smalti://default/PIN\n"), env)
        // The value's SHA-256, so the typed command (kept by zsh's and Smalti's history) does not hold it.
        let checked = run(
            #"sh -c 'test "$(printf %s "$STRIPE_SECRET_KEY" | shasum -a 256 | cut -c1-64)" = fabf14cf5919c4b9282b66db4faa7891e7f64858439c8752421688a0afd0bee1 && echo moved'"#,
            name: "moved")
        waitFor(checked, toContain: "exit=0")
        XCTAssertTrue(contents(checked).contains("moved"), contents(checked))
        app.menuBars.menuBarItems["Ayuda"].click()
        app.menuBars.menuItems["Mostrar registros…"].click()
        let exported = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                ((try? FileManager.default.contentsOfDirectory(atPath: downloads.path(percentEncoded: false))) ?? [])
                    .contains { $0.hasSuffix(".log") }
            }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [exported], timeout: 10), .completed)
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))

        XCTAssertEqual(leaks(in: app.configFile.deletingLastPathComponent()), [])
        XCTAssertEqual(leaks(in: downloads), [])
    }

    /// Logs go to a `downloads` folder inside the temporary one, and are not revealed in Finder.
    private func launchSmaltiExportingLogs() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "smalti-c1-\(UUID().uuidString)")
        let downloads = folder.appending(path: "downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try launchSmalti([
            "-SmaltiDownloadsPath", downloads.path(percentEncoded: false),
            "-SmaltiOpenLog", folder.appending(path: "opened.log").path(percentEncoded: false),
        ])
        return downloads
    }

    func testMigrateWarnsGitHistory() throws {
        try launchSmalti()
        try writeEnvToMigrate()
        let folder = project.path(percentEncoded: false)
        app.run(
            #"git -C "\#(folder)" init -q && git -C "\#(folder)" -c user.name=t -c user.email=t@t -c commit.gpgsign=false add .env && git -C "\#(folder)" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm env"#
        )
        let committed = XCTNSPredicateExpectation(
            predicate: NSPredicate { [self] _, _ in
                FileManager.default.fileExists(atPath: project.appending(path: ".git/refs/heads").path)
                    && ((try? FileManager.default.contentsOfDirectory(
                        atPath: project.appending(path: ".git/refs/heads").path))?.isEmpty == false)
            }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [committed], timeout: 10), .completed)

        openMigration()

        let warning = app.descendants(matching: .any).matching(
            NSPredicate(format: "value BEGINSWITH %@", "Este archivo está en el historial de git"))
        XCTAssertTrue(warning.firstMatch.waitForExistence(timeout: 10))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.element("smalti.vault.migration").waitForNonExistence(timeout: 5))
        XCTAssertTrue(
            contents(project.appending(path: ".env")).contains(Self.migrated["PIN"] ?? "-"), "esc migrates nothing")
    }

    func testRecoveryReminderOnce() throws {
        try launchSmalti()
        try writeEnvToMigrate()
        try Data("EXTRA_TOKEN=extra-0123456789\n".utf8).write(to: project.appending(path: ".env.staging"))
        openMigration()
        app.typeKey(.return, modifierFlags: [])
        waitForStatus(containing: "Exporta una copia de recuperación")

        openPalette()
        app.typeText("migrar.env.staging")
        XCTAssertTrue(paletteRow("Migrar .env.staging al baúl —").waitForExistence(timeout: 5))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.element("smalti.vault.migration").waitForExistence(timeout: 10))
        app.typeKey(.return, modifierFlags: [])

        waitForStatus(containing: "1 secreto de .env.staging está en el baúl")
        XCTAssertFalse(
            (app.element("smalti.statusBar").value as? String ?? "").contains("copia de recuperación"),
            "the reminder is shown once")
    }

    // MARK: - Masking (T14)

    /// Every saved scrollback of this launch, decompressed.
    private func savedScrollback() -> String {
        let folder = app.stateDirectory.appending(path: "scrollback")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in
            (try? (Data(contentsOf: file) as NSData).decompressed(using: .lzfse)).map {
                String(decoding: $0 as Data, as: UTF8.self)
            }
        }.joined(separator: "\n")
    }

    func testSavedScrollbackIsMasked() throws {
        try launchSmalti()
        openPanel()
        app.typeKey(.escape, modifierFlags: [])

        app.run("echo printed-\(Self.value)")
        app.typeKey("q", modifierFlags: .command)

        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        let saved = savedScrollback()
        XCTAssertTrue(saved.contains("printed-smalti://default/KEY"), saved)
        XCTAssertFalse(saved.contains(Self.value), "the value reached the saved scrollback")
    }

    // MARK: - Review 2

    /// I5: quitting before the 30 s does not leave the value on the clipboard.
    func testACopiedValueLeavesWithTheApp() throws {
        try launchSmalti()
        openPanel()
        app.typeKey("c", modifierFlags: .command)
        waitForNotice("Copiado · se borra en 30 s")

        app.typeKey("q", modifierFlags: .command)

        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        XCTAssertNil(NSPasteboard.general.string(forType: .string))
    }

    /// I2: at its deadline the vault closes by itself and the panel shows it closed.
    func testTheVaultClosesAtItsDeadline() throws {
        try launchSmalti(config: "[vault]\nunlock_minutes = 1\n")
        openPanel()
        let status = app.element("smalti.vault.status")
        XCTAssertEqual(status.value as? String, "Abierto · se cierra en 1 min")

        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Cerrado"), object: status)

        XCTAssertEqual(XCTWaiter().wait(for: [closed], timeout: 80), .completed, "\(status.value ?? "")")
        XCTAssertTrue(app.element("smalti.vault.message.title").exists, "locked view")
    }

    /// Final review: a config reload that shortens the time closes an open vault, and the panel says so.
    func testShorterTimeOnReloadClosesTheVault() throws {
        try launchSmalti()
        openPanel()
        let status = app.element("smalti.vault.status")
        XCTAssertEqual(status.value as? String, "Abierto · se cierra en 10 min")
        app.writeConfig("[vault]\nunlock_minutes = 0\n")

        reloadConfigFromPalette()

        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Cerrado"), object: status)
        XCTAssertEqual(XCTWaiter().wait(for: [closed], timeout: 10), .completed, "\(status.value ?? "")")
    }

    // MARK: - Captures (on demand: TEST_RUNNER_SMALTI_CAPTURE=1), beside docs/specs/F11-assets/mockup-*.png

    private func capture(_ element: XCUIElement, as name: String) throws {
        let captures = FileManager.default.temporaryDirectory.appending(path: "smalti-captures")
        try FileManager.default.createDirectory(at: captures, withIntermediateDirectories: true)
        try element.screenshot().pngRepresentation.write(to: captures.appending(path: name))
    }

    private func captureVault(language: String) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SMALTI_CAPTURE"] == "1", "captures run on demand")
        self.language = language
        try launchSmalti(seed: [:])
        enterProject()
        let panel = app.element("smalti.vault")
        app.typeKey("b", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.element("smalti.vault.message.title").waitForExistence(timeout: 5))
        try capture(panel, as: "f11-vault-locked-\(language).png")
        app.typeKey("b", modifierFlags: [.command, .shift])
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
        // One run, so the audit has a line; it opens the vault ("Touch ID" says yes).
        // The audit's pane tag is «workspace · n»: a neutral workspace name, so captures show no user of the machine.
        openPalette()
        app.typeText(language == "en" ? "renameworkspace" : "renombrar")
        app.typeKey(.return, modifierFlags: [])
        app.typeText("acme")
        app.typeKey(.return, modifierFlags: [])
        let ran = run("printenv KEY", name: "capture")
        waitFor(ran, toContain: "exit=0")
        app.run("clear")
        app.typeKey("b", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.element("smalti.vault.secret.smalti://default/KEY").waitForExistence(timeout: 10))
        usleep(300_000)
        try capture(panel, as: "f11-vault-panel-\(language).png")
        app.typeKey(.tab, modifierFlags: [])
        usleep(300_000)
        try capture(panel, as: "f11-vault-audit-\(language).png")
        app.typeKey(.escape, modifierFlags: [])
        try Data("STRIPE_SECRET_KEY=sk_test_51HxYzAbCdEf\nSESSION_SECRET=a0b1c2d3e4f5a6b7\nPIN=4821\n".utf8).write(
            to: project.appending(path: ".env.local"))
        openPalette()
        app.typeText(language == "es" ? "migrar.env.local" : "migrate.env.local")
        app.typeKey(.return, modifierFlags: [])
        let card = app.element("smalti.vault.migration")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        usleep(300_000)
        try capture(card, as: "f11-vault-migrate-\(language).png")
        try capture(app.windows.firstMatch, as: "f11-vault-window-\(language).png")
        app.typeKey(.escape, modifierFlags: [])
    }

    func testCaptureVaultSpanish() throws { try captureVault(language: "es") }

    func testCaptureVaultEnglish() throws { try captureVault(language: "en") }
}
