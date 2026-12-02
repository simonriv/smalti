import Foundation
import SmaltiCore
import Testing

@testable import smalti

/// Spec F11 (C3): which variables `smalti run` resolves, and its options.
@Suite("Run references")
struct RunReferencesTests {
    private let root: URL
    private let app: URL

    init() throws {
        root = try RunHarness.temporaryDirectory()
        app = root.appending(path: "apps/web")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    }

    private func write(_ text: String, _ name: String, in folder: URL? = nil) throws {
        try Data(text.utf8).write(to: (folder ?? app).appending(path: name))
    }

    private func sources(_ environment: [String: String] = [:], envFiles: [String] = []) -> RunSources {
        RunSources(environment: environment, directory: app.path, root: root.path, envFiles: envFiles)
    }

    private func reference(_ text: String) -> SecretReference? { SecretReference(parsing: text) }

    @Test func aVariableHoldingAReferenceIsResolved() throws {
        let found = try RunReferences.collect(sources(["DB": "smalti://default/DB", "HOME": "/u"]), chosen: nil).get()

        #expect(found == ["DB": reference("smalti://default/DB")])
    }

    @Test func dotEnvFilesHereAndAtTheRootAreRead() throws {
        try write("A=smalti://default/A\nPLAIN=1\n", ".env")
        try write("B=smalti://default/B\n", ".env.local", in: root)

        let found = try RunReferences.collect(sources(), chosen: nil).get()

        #expect(found == ["A": reference("smalti://default/A"), "B": reference("smalti://default/B")])
    }

    @Test func templatesAreIgnored() throws {
        try write("A=smalti://default/A\n", ".env.example")

        #expect(try RunReferences.collect(sources(), chosen: nil).get().isEmpty)
    }

    @Test func aPlainValueAlreadyInTheEnvironmentIsKept() throws {
        try write("A=smalti://default/A\n", ".env")

        #expect(try RunReferences.collect(sources(["A": "local-value"]), chosen: nil).get().isEmpty)
    }

    @Test func clashingEnvironmentsNeedAChoice() throws {
        try write("DB=smalti://default/DB\nX=smalti://default/X\n", ".env")
        try write("DB=smalti://production/DB\n", ".env.production")

        let outcome = RunReferences.collect(sources(), chosen: nil)

        #expect(outcome == .failure(.conflict(variables: ["DB"], environments: ["default", "production"])))
    }

    @Test func aChosenEnvironmentKeepsOnlyItsReferences() throws {
        try write("DB=smalti://default/DB\nX=smalti://default/X\n", ".env")
        try write("DB=smalti://production/DB\n", ".env.production")

        let found = try RunReferences.collect(sources(), chosen: VaultEnvironment("production")).get()

        #expect(found == ["DB": reference("smalti://production/DB")])
    }

    @Test func anEnvFileOptionIsReadEvenWithAnyName() throws {
        try write("K=smalti://staging/K\n", "secrets.txt", in: root)

        let found = try RunReferences.collect(
            sources(envFiles: [root.appending(path: "secrets.txt").path]), chosen: nil
        ).get()

        #expect(found == ["K": reference("smalti://staging/K")])
    }

    @Test func aMissingEnvFileOptionIsAProblem() {
        #expect(
            RunReferences.collect(sources(envFiles: ["/nope/.env"]), chosen: nil) == .failure(.unreadable("/nope/.env"))
        )
    }

    /// Review 1 (I6): the `.env*` of a worktree's own top level, not the main checkout's.
    @Test func theCheckoutRootIsTheNearestGitEntry() throws {
        try FileManager.default.createDirectory(at: root.appending(path: ".git"), withIntermediateDirectories: true)
        let worktree = root.appending(path: "wt")
        try FileManager.default.createDirectory(
            at: worktree.appending(path: "apps/web"), withIntermediateDirectories: true)
        try Data("gitdir: ../.git/worktrees/wt\n".utf8).write(to: worktree.appending(path: ".git"))

        #expect(
            CheckoutRoot.of(worktree.appending(path: "apps/web").path, files: CLITreeFiles())
                == CLITreeFiles().realPath(worktree.path))
        #expect(CheckoutRoot.of(app.path, files: CLITreeFiles()) == CLITreeFiles().realPath(root.path))
    }

    @Test func outsideGitTheCheckoutRootIsTheFolder() throws {
        let lone = try RunHarness.temporaryDirectory()

        #expect(CheckoutRoot.of(lone.path, files: CLITreeFiles()) == CLITreeFiles().realPath(lone.path))
    }

    @Test func optionsBeforeTheProgram() throws {
        let options = try RunOptions.parse([
            "--env", "production", "--env-file", "a", "--env-file", "b", "npm", "run", "--env", "x",
        ])

        #expect(options.environment == VaultEnvironment("production"))
        #expect(options.envFiles == ["a", "b"])
        #expect(options.program == "npm")
        #expect(options.arguments == ["run", "--env", "x"])
    }

    @Test func doubleDashEndsTheOptions() throws {
        let options = try RunOptions.parse(["--", "--env"])

        #expect(options.program == "--env")
        #expect(options.environment == nil)
    }

    @Test(arguments: [[String](), ["--env"], ["--env", "bad env", "x"], ["--bogus", "x"], ["--"]])
    func badOptionsAreUsageErrors(arguments: [String]) {
        #expect(throws: RunProblem.usage) { try RunOptions.parse(arguments) }
    }

    @Test func wipingZeroesEveryValue() {
        let buffers = SecretBuffers(["A": Array("secret-a".utf8), "B": Array("secret-bb".utf8)])

        buffers.wipe()

        #expect(buffers.values.values.allSatisfy { $0.allSatisfy { $0 == 0 } })
    }

    @Test func wipingZeroesTheChildsEnvironmentBlock() {
        let block = EnvironmentBlock(plain: ["PATH": "/bin"], secrets: ["A": Array("secret-a".utf8)])
        let pointers = block.pointers.compactMap { $0 }
        let lengths = pointers.map { strlen($0) }

        block.wipe()

        for (pointer, length) in zip(pointers, lengths) {
            #expect(UnsafeBufferPointer(start: pointer, count: length).allSatisfy { $0 == 0 })
        }
        block.free()
    }
}
