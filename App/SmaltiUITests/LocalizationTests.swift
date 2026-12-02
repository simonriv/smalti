import XCTest

/// F7.7 (C1): with the app in English no interface text is Spanish. A walk through ⌘K, every menu, the help, the
/// Observatory, Appearance, the prompt studio, feedback, the session search, «About», the resume screen, status
/// messages (invalid config, no room for a pane) and the approval card; each surface's snapshot must hold no Spanish.
final class LocalizationTests: SmaltiUITestCase {
    override var launchesAtSetUp: Bool { false }
    private var offenders: [String] = []

    /// Texts a test may meet that are not interface: fixture data and names.
    private static let allowed: Set<String> = ["Smalti", "Smalti Dev"]

    /// The app's windows only: the menu bar holds the system's Apple menu, written in the Mac's language.
    private func collect(_ surface: String) {
        let snapshots = app.windows.allElementsBoundByIndex.map(\.debugDescription)
        record(surface, snapshots.flatMap(SpanishText.visibleTexts))
    }

    private func record(_ surface: String, _ texts: [String]) {
        let found = texts.filter { !Self.allowed.contains($0) && SpanishText.looksSpanish($0) }
        offenders += Set(found).sorted().map { "\(surface): \($0)" }
    }

    private func close() {
        app.typeKey(.escape, modifierFlags: [])
    }

    private func runFromPalette(_ query: String) {
        openPalette()
        app.typeText(query)
        app.typeKey(.return, modifierFlags: [])
    }

    func testEnglishInterfaceHasNoSpanish() {
        let english = XCUIApplication.isolatedSmalti(language: "en")
        english.writeConfig("[appearance]\nblur = 999\n")
        launch(english)
        collect("window and status bar")

        openPalette()
        collect("palette")
        for _ in 0..<12 {
            for _ in 0..<12 { app.typeKey(.downArrow, modifierFlags: []) }
            collect("palette")
        }
        close()

        // Smalti's own menus: the first bar item is the system's Apple menu.
        for item in app.menuBars.menuBarItems.allElementsBoundByIndex.dropFirst() {
            item.click()
            record("menu \(item.title)", SpanishText.visibleTexts(in: item.debugDescription))
            close()
        }

        app.typeKey("?", modifierFlags: .command)
        XCTAssertTrue(app.element("smalti.help").waitForExistence(timeout: 5))
        for _ in 0..<10 {
            collect("help")
            for _ in 0..<15 { app.typeKey(.downArrow, modifierFlags: []) }
        }
        close()

        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(app.element("smalti.appearance").waitForExistence(timeout: 5))
        collect("appearance")
        close()

        runFromPalette("prompt studio")
        XCTAssertTrue(app.element("smalti.studio").waitForExistence(timeout: 5))
        collect("prompt studio")
        close()

        runFromPalette("report a problem")
        XCTAssertTrue(app.element("smalti.feedback").waitForExistence(timeout: 5))
        collect("feedback")
        close()

        app.typeKey("o", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.element("sessions.search").waitForExistence(timeout: 5))
        collect("session search")
        close()

        runFromPalette("Welcome to Smalti")
        XCTAssertTrue(app.element("smalti.welcome").waitForExistence(timeout: 5))
        collect("welcome")
        close()

        runFromPalette("About Smalti")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 10))
        collect("about")

        XCTAssertTrue(offenders.isEmpty, "Spanish in the English interface: " + offenders.joined(separator: " | "))
    }

    func testEnglishObservatoryHasNoSpanish() throws {
        let english = XCUIApplication.isolatedSmalti(language: "en")
        try english.installObservatoryFixture(
            from: Bundle(for: Self.self), newestFirst: ["projects/-fixture-work-x/tools-session.jsonl"])
        launch(english)

        app.typeKey("a", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.element("smalti.observatory").waitForExistence(timeout: 5))
        let rows = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'smalti.observatory.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 15))
        collect("observatory")
        app.typeKey("a", modifierFlags: [.command, .shift])
        collect("status bar figures")

        XCTAssertTrue(offenders.isEmpty, "Spanish in the English Observatory: " + offenders.joined(separator: " | "))
    }

    /// F8 (C5): the processes and ports views, the tree, a notice and the confirmation to force, in English.
    func testEnglishProcessesAndPortsHaveNoSpanish() throws {
        let english = XCUIApplication.isolatedSmalti(language: "en")
        english.launchArguments += ["-SmaltiStopGraceSeconds", "1"]
        launch(english)
        let listener = try PaneListener(outputFile: outputFile, ignoringTerm: true)
        let listening = start(listener)
        defer { listener.end(listening.pid) }

        openProcesses()
        collect("processes")
        app.typeKey("t", modifierFlags: .command)
        filter(listener.marker)
        XCTAssertTrue(app.element("smalti.processes.row.\(listening.pid)").waitForExistence(timeout: 10))
        collect("processes tree")
        app.typeKey(.upArrow, modifierFlags: [])
        // The pane's shell, protected: ⌘⌫ only shows why.
        let shell = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'smalti.processes.row.'")
        ).element(boundBy: 0)
        assertChosen(shell)
        XCTAssertTrue(shell.label.contains("zsh"), shell.label)
        app.typeKey(.delete, modifierFlags: .command)
        waitUntil { !self.notice().isEmpty }
        collect("protected notice")

        app.typeKey("u", modifierFlags: [.command, .shift])
        app.typeKey(.escape, modifierFlags: [])
        filter(listener.marker)
        let row = app.element("smalti.ports.row.\(listening.pid).tcp.\(listening.port)")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        collect("ports")
        assertChosen(row)
        app.typeKey(.delete, modifierFlags: .command)
        waitUntil { row.label.contains("not responding") }
        assertChosen(row)
        app.typeKey(.delete, modifierFlags: .command)
        XCTAssertTrue(app.element("smalti.processes.confirm").waitForExistence(timeout: 5))
        collect("force confirmation")
        app.typeKey(.escape, modifierFlags: [])

        XCTAssertTrue(
            offenders.isEmpty, "Spanish in the English processes views: " + offenders.joined(separator: " | "))
    }

    /// F9 (C9): the timeline's session, expanded tool, search and empty state, in English (Codex's English fixture).
    func testEnglishTimelineHasNoSpanish() throws {
        let english = XCUIApplication.isolatedSmalti(language: "en")
        let root = try TimelineFixture.root(for: english)
        try TimelineFixture.install(in: english, root: root, from: Bundle(for: Self.self), claude: false)
        SessionState.seed(
            [
                .init(
                    name: "acme", root: root, layout: "columns",
                    panes: [
                        .init(directory: root, process: "codex", harness: ("codex", TimelineFixture.codex)),
                        .init(directory: root),
                        .init(directory: root, process: "agy", harness: ("antigravity", "g1")),
                        .init(directory: root, process: "codex", harness: ("codex", nil)),
                    ])
            ], alwaysRestore: true, in: english)
        launch(english, shells: 4)

        app.typeKey("1", modifierFlags: .command)
        app.typeKey("t", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.element("smalti.timeline.session.title").waitForExistence(timeout: 10))
        // The last row is Codex's reply; one up is its failing `cat` call.
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(app.element("smalti.timeline.output").waitForExistence(timeout: 5))
        collect("timeline session")
        app.typeKey("c", modifierFlags: .command)
        collect("timeline copied")
        app.typeKey("f", modifierFlags: .command)
        app.typeText("missing")
        XCTAssertTrue(app.element("smalti.timeline.hit.1").waitForExistence(timeout: 10))
        collect("timeline search")
        app.typeText("zzz")
        let summary = app.element("smalti.timeline.search.summary")
        let nothing = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in (summary.value as? String ?? "").hasPrefix("Nothing matches") },
            object: nil)
        wait(for: [nothing], timeout: 10)
        collect("timeline no match")
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(app.element("smalti.timeline.empty").waitForExistence(timeout: 10))
        collect("timeline empty")
        app.typeKey("3", modifierFlags: .command)
        XCTAssertTrue(app.element("smalti.timeline.empty").waitForExistence(timeout: 10))
        collect("timeline fallback")
        app.typeKey("4", modifierFlags: .command)
        XCTAssertTrue(app.element("smalti.timeline.banner").waitForExistence(timeout: 10))
        collect("timeline unidentified")

        XCTAssertTrue(offenders.isEmpty, "Spanish in the English timeline: " + offenders.joined(separator: " | "))
    }

    /// F8.5: the ⌘O selector and the confirmation of a repo's layout, with a repo made for the test.
    func testEnglishProjectsHaveNoSpanish() throws {
        let repo = FileManager.default.temporaryDirectory.appending(path: "smalti-l10n-\(UUID().uuidString)/demo")
            .resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: repo.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: repo.appending(path: ".smalti"), withIntermediateDirectories: true)
        let json =
            #"{"smaltiLayout":1,"name":"demo","root":".","layout":"dwindle","panes":[{"directory":".","command":["true"]}]}"#
        try Data(json.utf8).write(to: repo.appending(path: ".smalti/layout.json"))
        let english = XCUIApplication.isolatedSmalti(language: "en")
        let root = repo.path(percentEncoded: false)
        let record: [String: Any] = [
            "root": root.hasSuffix("/") ? String(root.dropLast()) : root, "name": "demo",
            "lastOpened": "2026-11-25T10:00:00Z",
        ]
        try FileManager.default.createDirectory(at: english.stateDirectory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["version": 1, "projects": [record]])
            .write(to: english.stateDirectory.appending(path: "projects.json"))
        launch(english)

        app.typeKey("o", modifierFlags: .command)
        XCTAssertTrue(app.element("smalti.projects").waitForExistence(timeout: 5))
        collect("recent projects")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.element("smalti.projects.confirm").waitForExistence(timeout: 5))
        collect("project confirmation")
        close()

        XCTAssertEqual(offenders, [])
    }

    func testEnglishResumeScreenHasNoSpanish() {
        let english = XCUIApplication.isolatedSmalti(language: "en")
        SessionState.seed(
            [
                .init(
                    name: "web", root: "/tmp", layout: "columns",
                    panes: [
                        .init(directory: "/tmp", process: "zsh", lines: 120, commands: 4),
                        .init(directory: "/tmp", relaunch: ["nvim", "+3"], process: "nvim"),
                    ])
            ], alwaysRestore: false, in: english)
        self.app = english
        english.launch()

        XCTAssertTrue(app.element("smalti.restore").waitForExistence(timeout: 10))
        collect("resume screen")

        XCTAssertTrue(offenders.isEmpty, "Spanish in the English resume screen: " + offenders.joined(separator: " | "))
    }

    func testEnglishStatusMessagesHaveNoSpanish() {
        launch(XCUIApplication.isolatedSmalti(config: "[appearance]\nblur = 99\n", language: "en"))
        let status = app.element("smalti.statusBar")
        let invalid = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in (status.value as? String ?? "").contains("blur") }, object: nil)
        wait(for: [invalid], timeout: 10)
        record("invalid config", [status.value as? String ?? ""])

        // Splits until the window has no room for another pane (each ⌘D halves a pane).
        for _ in 0..<24 where !(status.value as? String ?? "").contains("No room") {
            app.typeKey("d", modifierFlags: .command)
        }
        XCTAssertTrue((status.value as? String ?? "").contains("No room"), status.value as? String ?? "")
        record("no room for a pane", [status.value as? String ?? ""])

        XCTAssertTrue(offenders.isEmpty, "Spanish in English status messages: " + offenders.joined(separator: " | "))
    }

    func testEnglishApprovalCardAndGuardReason() throws {
        launch(XCUIApplication.isolatedSmalti(language: "en"))
        let payload: [String: Any] = [
            "session_id": "8f2c1a90-4d3e-4b7a-9c11-2f6e5d4c3b2a", "hook_event_name": "PreToolUse", "cwd": "/tmp",
            "tool_name": "Bash", "tool_input": ["command": "terraform destroy -auto-approve"],
        ]
        let input = outputFile.appendingPathExtension("guard.json")
        let out = outputFile.appendingPathExtension("guard.out")
        try JSONSerialization.data(withJSONObject: payload).write(to: input)
        app.run(
            #"( "$SMALTI_CLI" guard PreToolUse < "\#(input.path(percentEncoded: false))" > "\#(out.path(percentEncoded: false))" ) &!"#
        )
        XCTAssertTrue(app.element("smalti.approvalCard").waitForExistence(timeout: 10))
        collect("approval card")
        app.typeKey(.escape, modifierFlags: [.command, .shift])
        let rejected = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                (try? String(contentsOf: out, encoding: .utf8))?.contains("The user rejected this command") == true
            }, object: nil)
        wait(for: [rejected], timeout: 10)

        XCTAssertTrue(offenders.isEmpty, "Spanish in the English approval: " + offenders.joined(separator: " | "))
    }

    /// A1: «aprobar siempre», its status line and ⌘K «Olvidar…» in English.
    func testEnglishRemoteApprovalHasNoSpanish() throws {
        launch(XCUIApplication.isolatedSmalti(language: "en"))
        let payload: [String: Any] = [
            "session_id": "8f2c1a90-4d3e-4b7a-9c11-2f6e5d4c3b2a", "hook_event_name": "PreToolUse", "cwd": "/tmp",
            "tool_name": "Bash", "tool_input": ["command": "terraform destroy -auto-approve"],
        ]
        let input = outputFile.appendingPathExtension("always.json")
        let out = outputFile.appendingPathExtension("always.out")
        try JSONSerialization.data(withJSONObject: payload).write(to: input)
        app.run(
            #"( "$SMALTI_CLI" guard PreToolUse < "\#(input.path(percentEncoded: false))" > "\#(out.path(percentEncoded: false))"; echo done >> "\#(out.path(percentEncoded: false))" ) &!"#
        )
        XCTAssertTrue(app.element("smalti.approvalCard").waitForExistence(timeout: 10))
        collect("approval card")
        app.typeKey(.return, modifierFlags: [.command, .shift, .option])
        let done = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                (try? String(contentsOf: out, encoding: .utf8))?.contains("done") == true
            }, object: nil)
        wait(for: [done], timeout: 10)
        collect("status after approving always")

        openPalette()
        app.typeText("forget")
        collect("palette forget")
        close()

        XCTAssertTrue(
            offenders.isEmpty, "Spanish in the English remote approval: " + offenders.joined(separator: " | "))
    }
}
