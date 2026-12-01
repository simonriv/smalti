import XCTest

/// F7.5 (C1, C8): guarded commands sent through the bundled `smalti guard` from a pane, as Claude Code's hook would,
/// wait on Smalti's card until the user decides. Never a real Claude: the hook payloads are written here.
final class ApprovalTests: SmaltiUITestCase {
    override var launchesAtSetUp: Bool { false }

    private var notices: URL { outputFile.appendingPathExtension("notices") }
    private let session = "8f2c1a90-4d3e-4b7a-9c11-2f6e5d4c3b2a"

    private static let replit = #"DATABASE_URL=postgres://u:p4ss@ep-x.neon.tech/db npm run db:push"#
    private static let dataTalks = "terraform destroy -auto-approve"
    private static let pocketOS = #"""
        curl -X POST https://backboard.railway.app/graphql/v2 -H "Authorization: Bearer $RAILWAY_TOKEN" -H "Content-Type: application/json" -d '{"query":"mutation { volumeDelete(volumeId: \"vol_1\") }"}'
        """#

    private func launchSmalti(_ extra: [String] = []) {
        let app = XCUIApplication.isolatedSmalti()
        app.launchArguments += ["-SmaltiNotificationLog", notices.path(percentEncoded: false)] + extra
        launch(app)
    }

    /// Writes the hook's JSON next to the output file and runs the CLI on it in the background (disowned, so closing
    /// the pane does not kill it); its stdout and exit status land in `out`.
    @discardableResult
    private func guardCommand(_ tool: [String: Any], name: String = "a") throws -> URL {
        let payload: [String: Any] = [
            "session_id": session, "hook_event_name": "PreToolUse", "cwd": "/tmp",
            "tool_name": tool["tool_name"] ?? "Bash",
            "tool_input": tool["tool_input"] ?? [:],
        ]
        let input = outputFile.appendingPathExtension("\(name).json")
        let out = outputFile.appendingPathExtension("\(name).out")
        try JSONSerialization.data(withJSONObject: payload).write(to: input)
        let (inPath, outPath) = (input.path(percentEncoded: false), out.path(percentEncoded: false))
        app.run(
            #"( "$SMALTI_CLI" guard PreToolUse < "\#(inPath)" > "\#(outPath)"; echo "exit=$?" >> "\#(outPath)" ) &!"#)
        return out
    }

    private func bash(_ command: String) -> [String: Any] {
        ["tool_name": "Bash", "tool_input": ["command": command]]
    }

    private func contents(_ file: URL) -> String {
        (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    }

    private func waitFor(_ file: URL, toContain text: String, timeout: TimeInterval = 10) {
        let done = XCTNSPredicateExpectation(
            predicate: NSPredicate { [self] _, _ in contents(file).contains(text) }, object: nil)
        XCTAssertEqual(
            XCTWaiter().wait(for: [done], timeout: timeout), .completed, "\(file.lastPathComponent): \(contents(file))")
    }

    private var card: XCUIElement { app.element("smalti.approvalCard") }

    private func expectCard(command: String, environment: String) {
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        let shown = app.element("smalti.approvalCommand")
        XCTAssertTrue((shown.value as? String ?? "").contains(command), "card shows \(shown.value ?? "nil")")
        let subject = app.element("smalti.approvalEnvironment")
        let named = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in (subject.value as? String ?? "").contains("contra \(environment)") },
            object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [named], timeout: 5), .completed, "subject: \(subject.value ?? "nil")")
    }

    /// The hook has not answered: nothing written, not even its exit status.
    private func expectStillWaiting(_ out: URL) {
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(contents(out), "", "the hook answered before the user decided")
    }

    // MARK: - C1: the three incidents

    func testReplitDbPushWaitsAndApprovesSilently() throws {
        launchSmalti()
        let out = try guardCommand(bash(Self.replit))

        expectCard(command: "npm run db:push", environment: "PROD")
        expectStillWaiting(out)
        app.typeKey(.return, modifierFlags: [.command, .shift])

        waitFor(out, toContain: "exit=0")
        XCTAssertEqual(contents(out), "exit=0\n")
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
    }

    func testDataTalksTerraformDestroyRejectedFromPalette() throws {
        launchSmalti()
        let out = try guardCommand(bash(Self.dataTalks))

        expectCard(command: "terraform destroy", environment: "PROD")
        expectStillWaiting(out)
        openPalette()
        app.typeText("rechazar")
        app.typeKey(.return, modifierFlags: [])

        waitFor(out, toContain: "exit=0")
        XCTAssertTrue(contents(out).contains(#""permissionDecision":"deny""#))
        XCTAssertTrue(contents(out).contains("rechazó en Smalti"))
    }

    func testPocketOSRailwayCurlRejectedByKeyboard() throws {
        launchSmalti()
        let out = try guardCommand(bash(Self.pocketOS))

        expectCard(command: "backboard.railway.app", environment: "PROD")
        expectStillWaiting(out)
        app.typeKey(.escape, modifierFlags: [.command, .shift])

        waitFor(out, toContain: "exit=0")
        XCTAssertTrue(contents(out).contains(#""permissionDecision":"deny""#))
    }

    // MARK: - C8: the card, the pane and the notification

    func testQueueShowsOneOfTwo() throws {
        launchSmalti()
        let first = try guardCommand(bash(Self.dataTalks), name: "a")
        expectCard(command: "terraform destroy", environment: "PROD")
        let second = try guardCommand(bash("supabase db push"), name: "b")

        expect(card, value: "1 de 2")
        app.typeKey(.return, modifierFlags: [.command, .shift])
        waitFor(first, toContain: "exit=0")
        expect(card, value: "1 de 1")
        XCTAssertEqual(contents(second), "")
        // A press right after the card changed is ignored on purpose (final review M2): read, then decide.
        Thread.sleep(forTimeInterval: 0.5)
        app.typeKey(.escape, modifierFlags: [.command, .shift])
        waitFor(second, toContain: "exit=0")
    }

    func testPaneIsAmberAndNotifies() throws {
        launchSmalti()
        let out = try guardCommand(bash(Self.dataTalks))
        expectCard(command: "terraform destroy", environment: "PROD")

        expect(app.elements("smalti.paneStatus").firstMatch, value: "waiting")
        let noticed = XCTNSPredicateExpectation(
            predicate: NSPredicate { [self] _, _ in
                contents(notices).contains("Aprobación: `terraform destroy -auto-approve` contra PROD")
            }, object: nil)
        wait(for: [noticed], timeout: 5)

        app.typeKey(.return, modifierFlags: [.command, .shift])
        waitFor(out, toContain: "exit=0")
        expect(app.elements("smalti.paneStatus").firstMatch, value: "working")
    }

    func testExpiryDenies() throws {
        launchSmalti(["-SmaltiApprovalTimeoutSeconds", "3"])
        let out = try guardCommand(bash(Self.dataTalks))

        waitFor(out, toContain: "exit=0", timeout: 15)
        XCTAssertTrue(contents(out).contains("Nadie aprobó el comando en Smalti"))
    }

    func testClosingPaneDenies() throws {
        launchSmalti()
        app.typeKey("d", modifierFlags: .command)
        waitForShells(count: 2)
        let out = try guardCommand(bash(Self.dataTalks))
        expectCard(command: "terraform destroy", environment: "PROD")

        app.typeKey("w", modifierFlags: .command)

        waitFor(out, toContain: "exit=0")
        XCTAssertTrue(contents(out).contains("se cerró antes de aprobar"))
    }

    func testSecretDeniedWithoutCard() throws {
        launchSmalti()
        let out = try guardCommand(["tool_name": "Read", "tool_input": ["file_path": "/tmp/x/.env"]])

        waitFor(out, toContain: "exit=0")
        XCTAssertTrue(contents(out).contains(#""permissionDecision":"deny""#))
        XCTAssertFalse(card.exists)
        let status = app.element("smalti.statusBar")
        let said = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                (status.value as? String ?? "").contains("bloqueó la lectura de /tmp/x/.env")
            },
            object: nil)
        wait(for: [said], timeout: 5)
    }

    // MARK: - Intermediate review 2

    /// M6: the keys decide even while the help or the search bar is open.
    func testKeysDecideWithHelpOpen() throws {
        launchSmalti()
        let out = try guardCommand(bash(Self.dataTalks))
        expectCard(command: "terraform destroy", environment: "PROD")
        app.typeKey("?", modifierFlags: .command)
        XCTAssertTrue(app.element("smalti.help").waitForExistence(timeout: 5))

        app.typeKey(.return, modifierFlags: [.command, .shift])

        waitFor(out, toContain: "exit=0")
        XCTAssertEqual(contents(out), "exit=0\n")
    }

    /// M3: a theme change restyles a card already shown.
    func testCardFollowsTheTheme() throws {
        launchSmalti()
        let out = try guardCommand(bash(Self.dataTalks))
        expectCard(command: "terraform destroy", environment: "PROD")
        let before = card.title

        openPalette()
        app.typeText("siguientetema")
        app.typeKey(.return, modifierFlags: [])

        let restyled = XCTNSPredicateExpectation(
            predicate: NSPredicate { [self] _, _ in card.title != before && !card.title.isEmpty }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [restyled], timeout: 5), .completed, "card theme: \(card.title)")
        app.typeKey(.escape, modifierFlags: [.command, .shift])
        waitFor(out, toContain: "exit=0")
    }

    /// M5: in a small pane the card stays inside it.
    func testCardFitsASmallPane() throws {
        launchSmalti()
        // Splits until no other pane fits ("No cabe otro panel"): the focused pane is the smallest one.
        for _ in 2...9 {
            let before = app.elements("smalti.pane").count
            app.typeKey("d", modifierFlags: .command)
            Thread.sleep(forTimeInterval: 0.6)
            if app.elements("smalti.pane").count == before { break }
        }
        waitForShells(count: app.elements("smalti.pane").count)
        let out = try guardCommand(bash(Self.pocketOS + "\n" + String(repeating: "# line\n", count: 20)))
        XCTAssertTrue(card.waitForExistence(timeout: 10))

        let pane = app.elements("smalti.pane").matching(NSPredicate(format: "value == 'focused'")).firstMatch
        XCTAssertTrue(pane.frame.insetBy(dx: -1, dy: -1).contains(card.frame), "card \(card.frame) pane \(pane.frame)")
        XCTAssertGreaterThan(card.frame.width, 0)
        app.typeKey(.escape, modifierFlags: [.command, .shift])
        waitFor(out, toContain: "exit=0")
    }

    // MARK: - Captures (on demand: TEST_RUNNER_SMALTI_CAPTURE=1)

    private func capture(_ element: XCUIElement, as name: String) throws {
        let captures = FileManager.default.temporaryDirectory.appending(path: "smalti-captures")
        try FileManager.default.createDirectory(at: captures, withIntermediateDirectories: true)
        try element.screenshot().pngRepresentation.write(to: captures.appending(path: name))
    }

    func testCaptureCardAndPalette() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SMALTI_CAPTURE"] == "1", "captures run on demand")
        launchSmalti()
        let first = try guardCommand(bash("supabase db push"), name: "a")
        expectCard(command: "supabase db push", environment: "PROD")
        let second = try guardCommand(bash(Self.pocketOS), name: "b")
        expect(card, value: "1 de 2")
        usleep(300_000)

        try capture(card, as: "f75-approval-card.png")
        try capture(app.windows.firstMatch, as: "f75-approval-window.png")
        openPalette()
        app.typeText("aprobar")
        usleep(300_000)
        try capture(app.element("smalti.palette"), as: "f75-palette-approvals.png")
        app.typeKey(.escape, modifierFlags: [])

        app.typeKey(.escape, modifierFlags: [.command, .shift])
        // The card changed: a key inside the reread pause is ignored.
        usleep(600_000)
        app.typeKey(.escape, modifierFlags: [.command, .shift])
        waitFor(first, toContain: "exit=0")
        waitFor(second, toContain: "exit=0")
    }

    func testCardIsRedacted() throws {
        launchSmalti()
        let out = try guardCommand(bash(Self.replit))
        expectCard(command: "npm run db:push", environment: "PROD")

        XCTAssertFalse((app.element("smalti.approvalCommand").value as? String ?? "").contains("p4ss"))
        app.typeKey(.escape, modifierFlags: [.command, .shift])
        waitFor(out, toContain: "exit=0")
    }

    // MARK: - A1: approving at a distance

    private func expectStatus(containing text: String) {
        let status = app.element("smalti.statusBar")
        let said = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in (status.value as? String ?? "").contains(text) }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [said], timeout: 5), .completed, "status: \(status.value ?? "nil")")
    }

    /// A1-C1: nobody decides in Smalti, so the hook asks with Claude's own prompt; the card and the amber go away.
    func testUnansweredRequestIsHandedToClaude() throws {
        launchSmalti(["-SmaltiDelegateAfterSeconds", "4"])
        let out = try guardCommand(bash(Self.dataTalks))
        // Only that it showed: reading the whole card could race the hand-over.
        XCTAssertTrue(card.waitForExistence(timeout: 10))

        waitFor(out, toContain: "exit=0", timeout: 15)

        XCTAssertTrue(contents(out).contains(#""permissionDecision":"ask""#), contents(out))
        XCTAssertTrue(contents(out).contains("Nadie lo aprobó en el Mac"), contents(out))
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        expect(app.elements("smalti.paneStatus").firstMatch, value: "working")
        expectStatus(containing: "Aprobación pasada a Claude")
    }

    /// A1-C2: with the screen locked the request goes to Claude at once: no card, no notification.
    func testLockedScreenHandsOverAtOnce() throws {
        launchSmalti(["-SmaltiScreenLocked", "YES"])
        let out = try guardCommand(bash(Self.dataTalks))

        waitFor(out, toContain: "exit=0", timeout: 10)

        XCTAssertTrue(contents(out).contains(#""permissionDecision":"ask""#), contents(out))
        XCTAssertFalse(card.exists)
        XCTAssertFalse(contents(notices).contains("Aprobación"), "notified: \(contents(notices))")
    }

    /// Approves `command` with ⌥⇧⌘↩ and waits for the silent answer.
    private func approveAlways(_ command: String, name: String) throws {
        let out = try guardCommand(bash(command), name: name)
        expectCard(command: command, environment: "PROD")
        XCTAssertTrue(app.element("smalti.approvalAlways").exists)
        app.typeKey(.return, modifierFlags: [.command, .shift, .option])
        waitFor(out, toContain: "exit=0")
        XCTAssertEqual(contents(out), "exit=0\n")
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        expectStatus(containing: "Aprobación guardada en")
    }

    /// A1-C6: the same command in the same project is approved without a card the next time.
    func testApproveAlwaysSkipsTheCardNextTime() throws {
        launchSmalti()
        try approveAlways(Self.dataTalks, name: "a")

        let again = try guardCommand(bash(Self.dataTalks), name: "b")

        waitFor(again, toContain: "exit=0")
        XCTAssertEqual(contents(again), "exit=0\n")
        XCTAssertFalse(card.exists)
        expectStatus(containing: "Aprobado por regla de")
    }

    /// A1-C6: another command, even one character apart, asks again.
    func testAnotherCommandStillAsks() throws {
        launchSmalti()
        try approveAlways(Self.dataTalks, name: "a")

        let other = try guardCommand(bash(Self.dataTalks + " "), name: "b")

        expectCard(command: "terraform destroy", environment: "PROD")
        app.typeKey(.escape, modifierFlags: [.command, .shift])
        waitFor(other, toContain: "exit=0")
    }

    /// Runs the ⌘K entry titled `title` once its row shows.
    private func runFromPalette(_ query: String, title: String) {
        openPalette()
        app.typeText(query)
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5), "no palette row \(title)")
        app.typeKey(.return, modifierFlags: [])
    }

    /// A1-C8: forgetting all from ⌘K makes the card ask again.
    func testForgetAllFromPaletteAsksAgain() throws {
        launchSmalti()
        try approveAlways(Self.dataTalks, name: "a")

        runFromPalette("olvidar aprobaciones", title: "Olvidar aprobaciones de “\(projectName)”")
        expectStatus(containing: "olvidadas")
        let again = try guardCommand(bash(Self.dataTalks), name: "b")

        expectCard(command: "terraform destroy", environment: "PROD")
        app.typeKey(.escape, modifierFlags: [.command, .shift])
        waitFor(again, toContain: "exit=0")
    }

    /// A1-C8: forgetting one command from ⌘K makes the card ask again for it.
    func testForgetOneFromPaletteAsksAgain() throws {
        launchSmalti()
        try approveAlways(Self.dataTalks, name: "a")

        runFromPalette("olvidar “terraform", title: "Olvidar “\(Self.dataTalks)” en \(projectName)")
        expectStatus(containing: "olvidadas")
        let again = try guardCommand(bash(Self.dataTalks), name: "b")

        expectCard(command: "terraform destroy", environment: "PROD")
        app.typeKey(.escape, modifierFlags: [.command, .shift])
        waitFor(again, toContain: "exit=0")
    }

    /// A1: ⌘K «Aprobar siempre…» remembers like the key.
    func testApproveAlwaysFromPalette() throws {
        launchSmalti()
        let first = try guardCommand(bash(Self.dataTalks), name: "a")
        expectCard(command: "terraform destroy", environment: "PROD")

        // Approval rows are not static texts; «aprobar siempre» matches only this entry.
        openPalette()
        app.typeText("aprobar siempre")
        usleep(400_000)
        app.typeKey(.return, modifierFlags: [])
        waitFor(first, toContain: "exit=0")
        let again = try guardCommand(bash(Self.dataTalks), name: "b")

        waitFor(again, toContain: "exit=0")
        XCTAssertEqual(contents(again), "exit=0\n")
    }

    /// The project the isolated app's panes and requests share (`-SmaltiProjectPermissionsRoot`).
    private var projectName: String {
        let arguments = app.launchArguments
        guard let index = arguments.firstIndex(of: "-SmaltiProjectPermissionsRoot"), index + 1 < arguments.count
        else { return "" }
        return URL(filePath: arguments[index + 1]).lastPathComponent
    }
}
