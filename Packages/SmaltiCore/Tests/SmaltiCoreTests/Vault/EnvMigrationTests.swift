import Testing

@testable import SmaltiCore

/// Spec F11: what migrating a `.env` stores and how the file is left.
@Suite("Env migration plan")
struct EnvMigrationTests {
    private func plan(
        _ text: String, named name: String = ".env", excluding: Set<String> = [], as environment: String? = nil
    )
        -> EnvMigration?
    {
        EnvMigration.plan(
            file: EnvFile(bytes: Array(text.utf8)), fileName: name,
            excluding: Set(excluding.compactMap(SecretName.init)),
            environment: environment.flatMap(VaultEnvironment.init))
    }

    private func secrets(_ migration: EnvMigration?) -> [String: String] {
        Dictionary(uniqueKeysWithValues: (migration?.secrets ?? [:]).map { ($0.key.raw, $0.value) })
    }

    @Test func storesValuesAndWritesReferences() throws {
        let migration = try #require(plan("A=secret-1\nB=\"two words\"\n", named: ".env.production"))

        #expect(migration.environment.raw == "production")
        #expect(secrets(migration) == ["A": "secret-1", "B": "two words"])
        #expect(
            String(decoding: migration.rewritten, as: UTF8.self)
                == "A=smalti://production/A\nB=smalti://production/B\n")
    }

    @Test func lastRepeatedValueWins() {
        #expect(secrets(plan("K=a\nK=b\n")) == ["K": "b"])
    }

    @Test func excludedNamesStay() throws {
        let migration = try #require(plan("A=x1\nPORT=3000\n", excluding: ["PORT"]))

        #expect(secrets(migration) == ["A": "x1"])
        #expect(String(decoding: migration.rewritten, as: UTF8.self) == "A=smalti://default/A\nPORT=3000\n")
    }

    @Test func referencesEmptyValuesAndExpansionsAreNotMigrated() {
        #expect(secrets(plan("A=smalti://default/A\nB=\nC=${A}\nD=v\n")) == ["D": "v"])
    }

    @Test func chosenEnvironmentOverridesTheName() throws {
        let migration = try #require(plan("A=x\n", named: ".env.local", as: "qa"))

        #expect(migration.environment.raw == "qa")
    }

    @Test func templatesAreNotPlanned() {
        #expect(plan("A=x\n", named: ".env.example") == nil)
    }

    @Test func noLeftoversAfterTheRewrite() throws {
        let migration = try #require(plan("A=secret-1\n"))

        #expect(migration.leftovers(in: migration.rewritten).isEmpty)
    }

    @Test func valueStillInACommentIsALeftover() throws {
        let migration = try #require(plan("# old: secret-1\nA=secret-1\n"))

        #expect(migration.leftovers(in: migration.rewritten).map(\.raw) == ["A"])
    }

    @Test func entryThatIsNotAReferenceIsALeftover() throws {
        let migration = try #require(plan("A=ab\n"))

        #expect(migration.leftovers(in: Array("A=ab\n".utf8)).map(\.raw) == ["A"])
    }

    @Test func shortValuesAreNotSearchedAsText() throws {
        let migration = try #require(plan("# port 30\nA=30\n"))

        #expect(migration.leftovers(in: migration.rewritten).isEmpty)
    }
}
