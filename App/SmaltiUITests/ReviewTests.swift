import XCTest

/// F10: integration commands sent through the bundled `smalti guard`, as Claude Code's hook would, wait for a review
/// in Smalti's own Neovim mode. Never a real Claude, never the user's Neovim config, always a throwaway repository.
final class ReviewTests: SmaltiUITestCase {
    override var launchesAtSetUp: Bool { false }

    private static let nvim = ["/opt/homebrew/bin/nvim", "/usr/local/bin/nvim"].first {
        FileManager.default.isExecutableFile(atPath: $0)
    }
    private func launchSmalti(review: Bool, _ extra: [String] = [], language: String = "es") throws {
        let nvim = try XCTUnwrap(Self.nvim, "these tests need Neovim 0.10 or later")
        let config = review ? "[review]\nenabled = true\nbase_branches = [\"develop\"]\n" : ""
        let app = XCUIApplication.isolatedSmalti(language: language)
        app.writeConfig(config)
        app.launchArguments += ["-SmaltiReviewNvim", nvim] + extra
        launch(app)
    }

    /// Outside the runner's container, made by the pane's shell: the runner is sandboxed, and Smalti's git must
    /// read the repository.
    private lazy var repo = URL(filePath: "/private/tmp/smalti-review-\(UUID().uuidString.prefix(8))")

    /// `develop`, and `feature/x` with one commit on top, written by a script the pane's shell runs.
    private func makeRepository() throws {
        let path = repo.path(percentEncoded: false)
        let script = """
            set -e
            export GIT_CONFIG_NOSYSTEM=1 HOME="\(path)"
            git() { /usr/bin/git -c user.name=T -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
            mkdir -p "\(path)" && cd "\(path)"
            git init -q -b develop
            printf 'one\\ntwo\\nthree\\n' > app.txt
            printf 'keep\\n' > notes.md
            git add -A && git commit -q -m base
            git checkout -q -b feature/x
            printf 'one\\nTWO\\nthree\\nfour\\n' > app.txt
            printf 'keep\\nmore\\n' > notes.md
            git commit -q -am work
            """
        let file = outputFile.appendingPathExtension("repo.sh")
        let done = outputFile.appendingPathExtension("repo.done")
        try Data(script.utf8).write(to: file)
        app.run(#"sh "\#(file.path(percentEncoded: false))" && touch "\#(done.path(percentEncoded: false))"; clear"#)
        let made = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in FileManager.default.fileExists(atPath: done.path(percentEncoded: false)) },
            object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [made], timeout: 15), .completed, "the repository was not made")
    }

    // MARK: - The hook

    /// Writes the hook's JSON and runs the CLI on it in the background (disowned); stdout and exit status land in
    /// the returned file.
    @discardableResult
    private func guardCommand(_ command: String, name: String = "a", after seconds: Int = 0) throws -> URL {
        let payload: [String: Any] = [
            "session_id": "8f2c1a90-4d3e-4b7a-9c11-2f6e5d4c3b2a", "hook_event_name": "PreToolUse",
            "cwd": repo.path(percentEncoded: false), "tool_name": "Bash", "tool_input": ["command": command],
        ]
        let input = outputFile.appendingPathExtension("\(name).json")
        let out = outputFile.appendingPathExtension("\(name).out")
        try JSONSerialization.data(withJSONObject: payload).write(to: input)
        let (inPath, outPath) = (input.path(percentEncoded: false), out.path(percentEncoded: false))
        app.run(
            #"( sleep \#(seconds); "$SMALTI_CLI" guard PreToolUse < "\#(inPath)" > "\#(outPath)"; echo "exit=$?" >> "\#(outPath)" ) &!"#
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

    private var terminals: XCUIElementQuery { app.elements("smalti.terminal") }

    private func waitForTerminals(_ count: Int, timeout: TimeInterval = 15) {
        let done = XCTNSPredicateExpectation(
            predicate: NSPredicate { [self] _, _ in terminals.count == count }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: timeout), .completed, "terminals: \(terminals.count)")
    }

    private func waitForReviewPane(showing text: String, timeout: TimeInterval = 15) {
        let review = terminals.element(boundBy: 1)
        let shown = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in (review.value as? String)?.contains(text) == true }, object: nil)
        XCTAssertEqual(
            XCTWaiter().wait(for: [shown], timeout: timeout), .completed,
            "review pane: \((review.value as? String ?? "nil").replacingOccurrences(of: "\n", with: " ⏎ "))")
    }

    // MARK: - C1 and opening

    func testDisabledLetsPushThrough() throws {
        try launchSmalti(review: false)
        try makeRepository()

        let out = try guardCommand("git push origin feature/x")

        waitFor(out, toContain: "exit=0")
        XCTAssertEqual(contents(out), "exit=0\n")
        XCTAssertEqual(terminals.count, 1)
    }

    func testIntegrationOpensReview() throws {
        try launchSmalti(review: true)
        try makeRepository()

        let out = try guardCommand("git push origin feature/x")

        waitForTerminals(2)
        waitForReviewPane(showing: "M app.txt")
        XCTAssertEqual(contents(out), "", "the hook answered before the user decided")
    }

    // MARK: - C5, C8: deciding from Smalti

    private var card: XCUIElement { app.element("smalti.approvalCard") }

    private func expectReviewCard() {
        XCTAssertTrue(card.waitForExistence(timeout: 15), "no review card")
        let command = app.element("smalti.approvalCommand")
        XCTAssertTrue((command.value as? String ?? "").contains("git push"), "card shows \(command.value ?? "nil")")
    }

    func testApproveLetsCommandThrough() throws {
        try launchSmalti(review: true)
        try makeRepository()
        let out = try guardCommand("git push origin feature/x")
        waitForTerminals(2)
        expectReviewCard()

        app.typeKey(.return, modifierFlags: [.command, .shift])

        waitFor(out, toContain: "exit=0")
        XCTAssertEqual(contents(out), "exit=0\n")
        waitForTerminals(1)
        let reviews = app.stateDirectory.appending(path: "reviews").path(percentEncoded: false)
        let manifests = ((try? FileManager.default.contentsOfDirectory(atPath: reviews)) ?? []).filter {
            $0.hasSuffix("-manifest.json")
        }
        XCTAssertEqual(manifests, [], "a decided review left its manifest")
        let again = try guardCommand("gh pr merge 1", name: "b")
        waitFor(again, toContain: "exit=0")
        XCTAssertEqual(terminals.count, 1, "the same diff asked again")
        app.run(
            "git -C '\(repo.path(percentEncoded: false))' -c user.name=T -c user.email=t@e commit -q --allow-empty -m more; clear"
        )
        let third = try guardCommand("git push", name: "c")
        waitForTerminals(2)
        XCTAssertEqual(contents(third), "")
    }

    func testRejectWithoutCommentsDenies() throws {
        try launchSmalti(review: true)
        try makeRepository()
        let out = try guardCommand("git push origin feature/x")
        waitForTerminals(2)
        expectReviewCard()

        app.typeKey(.escape, modifierFlags: [.command, .shift])

        waitFor(out, toContain: "exit=0")
        XCTAssertTrue(contents(out).contains("\"permissionDecision\":\"deny\""), contents(out))
        XCTAssertTrue(contents(out).contains("no aprobó"), contents(out))
        waitForTerminals(1)
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
    }

    func testCommandPaletteReopens() throws {
        try launchSmalti(review: true)
        try makeRepository()
        let out = try guardCommand("git push origin feature/x")
        waitForTerminals(2)
        waitForReviewPane(showing: "M app.txt")

        app.typeText("q")
        waitForTerminals(1)
        expectReviewCard()
        openPalette()
        app.typeText("reabrir")
        app.typeKey(.return, modifierFlags: [])

        waitForTerminals(2)
        waitForReviewPane(showing: "M app.txt")
        XCTAssertEqual(contents(out), "", "closing Neovim decided the review")
    }

    // MARK: - C4, C7, C8 and C11

    /// C4: two comments in two files, written only with the keys of Neovim's help line, reach Claude as one prompt.
    func testCommentsReachClaudeAsOnePrompt() throws {
        try launchSmalti(review: true)
        try makeRepository()
        let out = try guardCommand("git push origin feature/x")
        waitForTerminals(2)
        waitForReviewPane(showing: "M app.txt")

        app.typeText("c")
        app.typeText("uno")
        app.typeKey(.return, modifierFlags: [])
        app.typeKey(.tab, modifierFlags: [])
        app.typeText("c")
        app.typeText("dos")
        app.typeKey(.return, modifierFlags: [])
        app.typeText("S")

        waitFor(out, toContain: "exit=0")
        let answer = contents(out)
        XCTAssertEqual(answer.components(separatedBy: "\"permissionDecision\":\"deny\"").count, 2, answer)
        for part in ["2 comentarios", "app.txt, l", "notes.md, l", "> one", "> keep", "uno", "dos"] {
            XCTAssertTrue(answer.contains(part), "\(part) missing in \(answer)")
        }
        waitForTerminals(1)
    }

    /// C7: past the deadline the review stays open; approving later is typed into the agent's pane once it waits.
    func testExpiredReviewDeliversWhenAgentWaits() throws {
        try launchSmalti(review: true, ["-SmaltiApprovalTimeoutSeconds", "3"])
        try makeRepository()
        let out = try guardCommand("git push origin feature/x")
        waitForTerminals(2)
        waitFor(out, toContain: "sigue abierta")

        app.typeKey(.return, modifierFlags: [.command, .shift])
        waitForTerminals(1)
        let typed = outputFile.appendingPathExtension("typed")
        let session = #"{"session_id":"8f2c1a90-4d3e-4b7a-9c11-2f6e5d4c3b2a","source":"startup"}"#
        app.run(
            #"printf '\#(session)' | "$SMALTI_CLI" event SessionStart; printf '\#(session)' | "$SMALTI_CLI" event Stop; cat > "\#(typed.path(percentEncoded: false))""#
        )

        waitFor(typed, toContain: "Revisión aprobada en Smalti")
    }

    /// C8: closing the agent's pane denies the held command and closes the review pane.
    func testClosingAgentPaneDenies() throws {
        try launchSmalti(review: true)
        try makeRepository()
        let out = try guardCommand("git push origin feature/x")
        waitForTerminals(2)

        app.typeKey("1", modifierFlags: .command)
        app.typeKey("w", modifierFlags: .command)

        waitFor(out, toContain: "exit=0")
        XCTAssertTrue(contents(out).contains("\"permissionDecision\":\"deny\""), contents(out))
        waitForTerminals(0)
    }

    /// C11: in English the card and Neovim's review mode hold no Spanish.
    func testEnglishReviewHasNoSpanish() throws {
        try launchSmalti(review: true, language: "en")
        try makeRepository()
        _ = try guardCommand("git push origin feature/x")
        waitForTerminals(2)
        waitForReviewPane(showing: "Tab file")
        expectReviewCard()

        let texts = app.windows.allElementsBoundByIndex.map(\.debugDescription).flatMap(SpanishText.visibleTexts)
        let spanish = texts.filter { SpanishText.looksSpanish($0) && !["Smalti", "Smalti Dev"].contains($0) }

        XCTAssertEqual(Set(spanish).sorted(), [])
        XCTAssertTrue(app.element("smalti.approvalCard").label.contains("Review before integrating"))
    }

    /// Review 2 (I3): the review opens in the agent's workspace and never takes the focus of another one.
    func testReviewOpensInTheAgentsWorkspace() throws {
        try launchSmalti(review: true)
        try makeRepository()
        let out = try guardCommand("git push origin feature/x", after: 4)
        app.typeKey("n", modifierFlags: [.control, .command])
        waitForTerminals(1)

        Thread.sleep(forTimeInterval: 8)
        XCTAssertEqual(terminals.count, 1, "the review opened in the workspace the user is in")
        app.typeKey("1", modifierFlags: .control)

        waitForTerminals(2)
        waitForReviewPane(showing: "M app.txt")
        XCTAssertEqual(contents(out), "")
    }

    // MARK: - Captures (on demand: TEST_RUNNER_SMALTI_CAPTURE=1)

    private func capture(_ element: XCUIElement, as name: String) throws {
        let captures = FileManager.default.temporaryDirectory.appending(path: "smalti-captures")
        try FileManager.default.createDirectory(at: captures, withIntermediateDirectories: true)
        try element.screenshot().pngRepresentation.write(to: captures.appending(path: name))
    }

    private func captureReview(language: String) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SMALTI_CAPTURE"] == "1", "captures run on demand")
        try launchSmalti(review: true, language: language)
        // Committed captures show no host, user or path of the machine: a bare prompt, a neutral workspace name and
        // the repository's folder, with the hook's command cleared away.
        openPalette()
        app.typeText(language == "en" ? "renameworkspace" : "renombrar")
        app.typeKey(.return, modifierFlags: [])
        app.typeText("acme")
        app.typeKey(.return, modifierFlags: [])
        try makeRepository()
        app.run("PS1='%# '; cd '\(repo.path(percentEncoded: false))'; clear")
        _ = try guardCommand("git push origin feature/x", after: 2)
        app.run("clear")
        waitForTerminals(2)
        waitForReviewPane(showing: "M app.txt")
        app.typeText("c")
        app.typeText(language == "es" ? "falta" : "missing")
        app.typeKey(.return, modifierFlags: [])
        usleep(500_000)

        try capture(app.windows.firstMatch, as: "f10-review-window-\(language).png")
        try capture(card, as: "f10-review-card-\(language).png")
        openPalette()
        app.typeText(language == "es" ? "revisi" : "review")
        usleep(300_000)
        try capture(app.element("smalti.palette"), as: "f10-review-palette-\(language).png")
        app.typeKey(.escape, modifierFlags: [])
    }

    func testCaptureReviewSpanish() throws { try captureReview(language: "es") }

    func testCaptureReviewEnglish() throws { try captureReview(language: "en") }
}
