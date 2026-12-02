import Darwin
import Foundation
import SmaltiCore
import Testing

/// Spec F11 (C3, C5, C7): `smalti run` as a process, without a terminal, against a fake app on a temporary socket.
@MainActor
@Suite("Run command", .serialized)
struct RunCommandTests {
    private nonisolated static let value = #"tok-123/"abc""#
    private static let percent = "tok-123%2F%22abc%22"
    private static let json = #"tok-123/\"abc\""#
    private let folder: URL

    init() throws {
        folder = try RunHarness.temporaryDirectory()
    }

    private func app(_ answer: Result<[String: [UInt8]], VaultError>? = nil) throws -> FakeVaultApp {
        try FakeVaultApp(in: folder) { info in
            answer ?? .success(info.references.mapValues { _ in Array(Self.value.utf8) })
        }
    }

    private func environment(_ app: FakeVaultApp, _ extra: [String: String] = [:]) -> [String: String] {
        ["SMALTI_SOCKET": app.socket, "SMALTI_PANE_ID": PaneID().description, "DB": "smalti://default/DB"].merging(
            extra, uniquingKeysWith: { $1 })
    }

    private func read(_ name: String) -> String? {
        try? String(contentsOf: folder.appending(path: name), encoding: .utf8)
    }

    @Test func withoutReferencesTheProgramReplacesTheCLI() async throws {
        let outcome = try await RunHarness.run(["/bin/sh", "-c", "echo $$"], environment: [:], in: folder)

        #expect(outcome.stdout == "\(outcome.pid)\n")
        #expect(outcome.status == 0)
    }

    @Test func referencesWithoutTheSocketExit69WithoutLaunching() async throws {
        let outcome = try await RunHarness.run(
            ["/usr/bin/touch", "launched"], environment: ["DB": "smalti://default/DB"], in: folder)

        #expect(outcome.status == 69)
        #expect(outcome.stderr.contains("socket"))
        #expect(read("launched") == nil)
    }

    @Test func clashingEnvironmentsExit78NamingTheVariables() async throws {
        try Data("DB=smalti://default/DB\n".utf8).write(to: folder.appending(path: ".env"))
        try Data("DB=smalti://production/DB\n".utf8).write(to: folder.appending(path: ".env.production"))

        let outcome = try await RunHarness.run(["/usr/bin/true"], environment: [:], in: folder)

        #expect(outcome.status == 78)
        #expect(outcome.stderr.contains("DB"))
        #expect(outcome.stderr.contains("--env"))
    }

    @Test func aChosenEnvironmentAsksOnlyForItsReferences() async throws {
        try Data("DB=smalti://default/DB\n".utf8).write(to: folder.appending(path: ".env"))
        try Data("DB=smalti://production/DB\n".utf8).write(to: folder.appending(path: ".env.production"))
        let app = try app()
        defer { app.stop() }

        let outcome = try await RunHarness.run(
            ["--env", "production", "/usr/bin/true"],
            environment: environment(app, ["DB": ""]).filter { $0.key != "DB" },
            in: folder)

        #expect(outcome.status == 0)
        #expect(
            app.calls.withLock { $0.map(\.references) } == [["DB": SecretReference(parsing: "smalti://production/DB")!]]
        )
    }

    @Test func aDotenvStyleLoaderSeesTheValue() async throws {
        try Data("DB=smalti://default/DB\n".utf8).write(to: folder.appending(path: ".env"))
        let app = try app()
        defer { app.stop() }
        let loader = """
            import os
            for line in open('.env'):
                key, _, value = line.strip().partition('=')
                os.environ.setdefault(key, value)
            open('seen', 'w').write(os.environ['DB'])
            """

        let outcome = try await RunHarness.run(
            ["python3", "-I", "-c", loader], environment: environment(app).filter { $0.key != "DB" }, in: folder)

        #expect(outcome.status == 0)
        #expect(read("seen") == Self.value)
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/node")))
    func nodeEnvFileSeesTheValue() async throws {
        try Data("DB=smalti://default/DB\n".utf8).write(to: folder.appending(path: ".env"))
        let app = try app()
        defer { app.stop() }

        let outcome = try await RunHarness.run(
            ["node", "--env-file=.env", "-e", "require('fs').writeFileSync('seen', process.env.DB)"],
            environment: environment(app).filter { $0.key != "DB" }, in: folder)

        #expect(outcome.status == 0)
        #expect(read("seen") == Self.value)
    }

    @Test func theValueAndItsVariantsLeaveAsTheReference() async throws {
        let app = try app()
        defer { app.stop() }

        let outcome = try await RunHarness.run(
            ["/usr/bin/printf", "%s\\n%s\\n%s\\n", Self.value, Self.percent, Self.json], environment: environment(app),
            in: folder)

        #expect(outcome.stdout == "smalti://default/DB\nsmalti://default/DB\nsmalti://default/DB\n")
    }

    @Test func aPauseInsideTheValueReleasesTheStartAndMasksTheRest() async throws {
        let app = try app()
        defer { app.stop() }

        let outcome = try await RunHarness.run(
            ["/bin/sh", "-c", "printf 'start:tok-1'; sleep 0.05; printf '23/\"abc\"\\n'"],
            environment: environment(app),
            in: folder)

        #expect(outcome.stdout == "start:tok-1smalti://default/DB\n")
    }

    @Test func standardErrorStaysSeparateAndMasked() async throws {
        let app = try app()
        defer { app.stop() }
        let log = folder.appending(path: "err.log")

        let outcome = try await RunHarness.run(
            ["/bin/sh", "-c", "echo \"$DB\" >&2; echo out"], environment: environment(app), in: folder, stderrFile: log)

        #expect(outcome.stdout == "out\n")
        #expect(read("err.log") == "smalti://default/DB\n")
    }

    @Test func theChildsExitIsTheCLIs() async throws {
        let app = try app()
        defer { app.stop() }

        let outcome = try await RunHarness.run(["/bin/sh", "-c", "exit 3"], environment: environment(app), in: folder)

        #expect(outcome.status == 3)
    }

    @Test func theAppHearsHowTheChildEnded() async throws {
        let app = try app()
        defer { app.stop() }

        _ = try await RunHarness.run(
            ["/bin/sh", "-c", "echo \"$DB\"; exit 3"], environment: environment(app), in: folder)

        let end = await app.waitForEnd()
        #expect(end?.end == VaultRunEnd(exitStatus: 3, signal: nil, replacements: 1))
    }

    @Test func aMissingProgramExits127() async throws {
        let app = try app()
        defer { app.stop() }

        let outcome = try await RunHarness.run(["no-such-program-xyz"], environment: environment(app), in: folder)

        #expect(outcome.status == 127)
        #expect(outcome.stderr.contains("no-such-program-xyz"))
    }

    @Test func aMissingSecretExits78NamingItAndTheProject() async throws {
        let app = try app(.failure(.missing([SecretReference(parsing: "smalti://default/DB")!])))
        defer { app.stop() }

        let outcome = try await RunHarness.run(
            ["/usr/bin/touch", "launched"], environment: environment(app), in: folder)

        #expect(outcome.status == 78)
        #expect(outcome.stderr.contains("smalti://default/DB"))
        #expect(outcome.stderr.contains(folder.lastPathComponent))
        #expect(read("launched") == nil)
    }

    @Test(arguments: [VaultError.cancelled, .screenLocked])
    func aRefusedTouchIDExits77(error: VaultError) async throws {
        let app = try app(.failure(error))
        defer { app.stop() }

        let outcome = try await RunHarness.run(
            ["/usr/bin/touch", "launched"], environment: environment(app), in: folder)

        #expect(outcome.status == 77)
        #expect(read("launched") == nil)
    }

    @Test func aTurnedOffVaultLaunchesAsIsAndWarns() async throws {
        let app = try app(.failure(.disabled))
        defer { app.stop() }

        let outcome = try await RunHarness.run(
            ["/bin/sh", "-c", "echo \"$DB\""], environment: environment(app), in: folder)

        #expect(outcome.status == 0)
        #expect(outcome.stdout == "smalti://default/DB\n")
        #expect(outcome.stderr.contains("smalti://default/DB"))
    }

    @Test func aNestedRunDoesNotFilterAgain() async throws {
        let app = try app()
        defer { app.stop() }

        let outcome = try await RunHarness.run(
            ["/bin/sh", "-c", "echo $$; printf %s \"$DB\" > seen"],
            environment: environment(app, ["SMALTI_RUN_FILTERED": "1"]), in: folder)

        #expect(outcome.stdout == "\(outcome.pid)\n")
        #expect(read("seen") == Self.value)
    }

    @Test func theChildKnowsItIsFiltered() async throws {
        let app = try app()
        defer { app.stop() }

        let outcome = try await RunHarness.run(
            ["/bin/sh", "-c", "echo \"$SMALTI_RUN_FILTERED\""], environment: environment(app), in: folder)

        #expect(outcome.stdout == "1\n")
    }
}
