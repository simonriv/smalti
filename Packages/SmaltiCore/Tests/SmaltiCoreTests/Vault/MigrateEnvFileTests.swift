import Foundation
import SmaltiCoreTestSupport
import Testing

@testable import SmaltiCore

/// Spec F11 (C2): migrating a `.env` never loses a secret and leaves the file byte for byte but its values.
@MainActor
@Suite("Migrate env file")
struct MigrateEnvFileTests {
    private let key = FakeVaultKey()
    private let store = InMemoryVaultStore()
    private let files = InMemoryEnvFiles()
    private let project = ProjectKey(path: "/r/app")
    private let path = "/r/app/.env.production"
    private let original = "# db\nDATABASE_URL=\"postgres://u:p4ssw0rd@h/db\"\nPORT=3000\nTOKEN=tok_123456\n"

    private func subject() -> MigrateEnvFile {
        let session = VaultSession(key: key, store: store, settings: .standard, now: { Date() })
        return MigrateEnvFile(session: session, files: files, now: { Date(timeIntervalSince1970: 5) })
    }

    private func names(_ raw: [String]) -> Set<SecretName> { Set(raw.compactMap(SecretName.init)) }

    /// T13: each `.env*` of the folder with what it would migrate; a template is listed but never migrates, and a
    /// file whose values are all references already has nothing to move.
    @Test func filesListsEnvFilesWithTheirVariables() {
        files.files["/r/app/.env"] = Array("A=aaaaaaaa\nB=bbbbbbbb\n".utf8)
        files.files["/r/app/.env.production"] = Array(original.utf8)
        files.files["/r/app/.env.example"] = Array("A=\nB=\n".utf8)
        files.files["/r/app/.env.done"] = Array("A=smalti://default/A\n".utf8)
        files.files["/r/app/README.md"] = Array("A=b\n".utf8)
        files.files["/r/app/sub/.env"] = Array("A=aaaaaaaa\n".utf8)

        let found = subject().files(in: "/r/app")

        #expect(
            found == [
                MigratableEnvFile(path: "/r/app/.env", variables: 2, environment: "default"),
                MigratableEnvFile(path: "/r/app/.env.example", variables: 2, environment: nil),
                MigratableEnvFile(path: "/r/app/.env.production", variables: 3, environment: "production"),
            ])
    }

    @Test func previewNamesWithoutValues() async throws {
        files.files[path] = Array(original.utf8)

        let preview = try await subject().preview(file: path, project: project)

        #expect(preview.names.map(\.raw) == ["DATABASE_URL", "PORT", "TOKEN"])
        #expect(preview.environment.raw == "production")
        #expect(preview.tooShort.map(\.raw) == ["PORT"])
        #expect(!preview.isInGitHistory)
    }

    /// Mutation (review 1): only a value that expands another variable stays as an expansion.
    @Test func previewListsOnlyExpansions() async throws {
        files.files[path] = Array("TOKEN=tok_123456\nURL=\"https://${HOST}/x\"\nREF=smalti://default/REF\n".utf8)

        let preview = try await subject().preview(file: path, project: project)

        #expect(preview.expansions.map(\.raw) == ["URL"])
    }

    @Test func previewFlagsGitHistory() async throws {
        files.files[path] = Array(original.utf8)
        files.inGitHistory = [path]

        #expect(try await subject().preview(file: path, project: project).isInGitHistory)
    }

    @Test func previewOfATemplateIsRefused() async {
        files.files["/r/app/.env.example"] = Array("A=x\n".utf8)

        await #expect(throws: VaultError.self) {
            try await subject().preview(file: "/r/app/.env.example", project: project)
        }
    }

    @Test func migrationStoresAndRewrites() async throws {
        files.files[path] = Array(original.utf8)
        let migrate = subject()
        let preview = try await migrate.preview(file: path, project: project)

        let count = try await migrate.run(preview, excluding: names(["PORT"]), environment: nil, reason: "r")

        #expect(count == 2)
        #expect(
            String(decoding: files.files[path] ?? [], as: UTF8.self)
                == "# db\nDATABASE_URL=smalti://production/DATABASE_URL\nPORT=3000\nTOKEN=smalti://production/TOKEN\n")
        let stored = store.vault?.record(SecretReference(parsing: "smalti://production/TOKEN")!, in: project)
        #expect(stored?.value == Array("tok_123456".utf8))
    }

    @Test func failedFileWriteKeepsTheFile() async throws {
        files.files[path] = Array(original.utf8)
        files.failNextWrite = true
        let migrate = subject()
        let preview = try await migrate.preview(file: path, project: project)

        await #expect(throws: VaultError.self) {
            try await migrate.run(preview, excluding: [], environment: nil, reason: "r")
        }

        #expect(files.files[path] == Array(original.utf8))
    }

    @Test func failedVaultWriteKeepsTheFileAndTheVault() async throws {
        files.files[path] = Array(original.utf8)
        store.failNextWrite = true
        let migrate = subject()
        let preview = try await migrate.preview(file: path, project: project)

        await #expect(throws: VaultError.self) {
            try await migrate.run(preview, excluding: [], environment: nil, reason: "r")
        }

        #expect(files.files[path] == Array(original.utf8))
        #expect(store.vault == nil)
    }

    @Test func cancelledTouchIDKeepsEverything() async throws {
        let session = VaultSession(key: key, store: store, settings: .standard, now: { Date() })
        try await session.update(reason: "seed") { _ in }
        session.close()
        key.shouldCancel = true
        files.files[path] = Array(original.utf8)
        let migrate = MigrateEnvFile(session: session, files: files, now: { Date() })
        let preview = try await migrate.preview(file: path, project: project)

        await #expect(throws: VaultError.cancelled) {
            try await migrate.run(preview, excluding: [], environment: nil, reason: "r")
        }

        #expect(files.files[path] == Array(original.utf8))
    }

    /// Review 2 (I3): a line added while Touch ID was up is not lost: the file is checked again before it is written.
    @Test func fileChangedWhileTheVaultIsWrittenIsLeftAlone() async throws {
        files.files[path] = Array(original.utf8)
        let migrate = subject()
        let preview = try await migrate.preview(file: path, project: project)
        let changed = Array((original + "NEW=added-meanwhile\n").utf8)
        store.whileWriting = { [files, path] in files.files[path] = changed }

        await #expect(throws: VaultError.fileChanged(path)) {
            try await migrate.run(preview, excluding: [], environment: nil, reason: "r")
        }

        #expect(files.files[path] == changed)
    }

    /// Final review: `.env.local` after `.env`, both `default`, would overwrite a value already in the vault. The
    /// migration refuses, naming the variable; the file and the vault stay as they were.
    @Test func aDifferentValueAlreadyInTheVaultIsRefused() async throws {
        let local = "/r/app/.env.local"
        files.files["/r/app/.env"] = Array("DATABASE_URL=postgres://shared-db/app\n".utf8)
        files.files[local] = Array("DATABASE_URL=postgres://mine-db/app\nTOKEN=tok_123456\n".utf8)
        let migrate = subject()
        _ = try await migrate.run(
            try await migrate.preview(file: "/r/app/.env", project: project), excluding: [], environment: nil,
            reason: "r")
        let before = store.vault
        let preview = try await migrate.preview(file: local, project: project)

        await #expect(throws: VaultError.alreadyInVault(["DATABASE_URL"])) {
            try await migrate.run(preview, excluding: [], environment: nil, reason: "r")
        }

        #expect(files.files[local] == Array("DATABASE_URL=postgres://mine-db/app\nTOKEN=tok_123456\n".utf8))
        #expect(store.vault == before)
    }

    @Test func theSameValueAlreadyInTheVaultMigrates() async throws {
        let local = "/r/app/.env.local"
        files.files["/r/app/.env"] = Array("DATABASE_URL=postgres://shared-db/app\n".utf8)
        files.files[local] = Array("DATABASE_URL=postgres://shared-db/app\n".utf8)
        let migrate = subject()
        _ = try await migrate.run(
            try await migrate.preview(file: "/r/app/.env", project: project), excluding: [], environment: nil,
            reason: "r")

        let count = try await migrate.run(
            try await migrate.preview(file: local, project: project), excluding: [], environment: nil, reason: "r")

        #expect(count == 1)
    }

    @Test func fileChangedSincePreviewIsRefused() async throws {
        files.files[path] = Array(original.utf8)
        let migrate = subject()
        let preview = try await migrate.preview(file: path, project: project)
        files.files[path] = Array((original + "NEW=added-later\n").utf8)

        await #expect(throws: VaultError.self) {
            try await migrate.run(preview, excluding: [], environment: nil, reason: "r")
        }

        #expect(store.vault == nil)
    }

    @Test func valueLeftInACommentStopsBeforeAnything() async throws {
        files.files[path] = Array("# was tok_123456\nTOKEN=tok_123456\n".utf8)
        let migrate = subject()
        let preview = try await migrate.preview(file: path, project: project)

        await #expect(throws: VaultError.valuesStillInFile(["TOKEN"])) {
            try await migrate.run(preview, excluding: [], environment: nil, reason: "r")
        }

        #expect(store.vault == nil)
        #expect(files.writeCount == 0)
    }

    @Test func chosenEnvironmentIsUsed() async throws {
        files.files[path] = Array("A=value-1\n".utf8)
        let migrate = subject()
        let preview = try await migrate.preview(file: path, project: project)

        _ = try await migrate.run(preview, excluding: [], environment: VaultEnvironment("qa"), reason: "r")

        #expect(String(decoding: files.files[path] ?? [], as: UTF8.self) == "A=smalti://qa/A\n")
    }
}
