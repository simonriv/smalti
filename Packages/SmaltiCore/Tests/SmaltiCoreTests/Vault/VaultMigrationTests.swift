import Foundation
import SmaltiCore
import Testing

/// Spec F11 «Migrar un .env» and the mockup's migrate card and empty view.
@Suite("Vault migration screens")
struct VaultMigrationTests {
    private let env = MigratableEnvFile(path: "/r/acme/.env", variables: 6, environment: "default")
    private let production = MigratableEnvFile(
        path: "/r/acme/.env.production", variables: 4, environment: "production")
    private let template = MigratableEnvFile(path: "/r/acme/.env.example", variables: 3, environment: nil)

    private func set() throws -> WorkspaceSet {
        let root = try WorkingDirectory(path: "/tmp/acme")
        return WorkspaceSet(
            first: Workspace.empty(name: "acme", rootDirectory: root, layout: DwindleLayout())
                .adding(Pane(id: PaneID(), workingDirectory: root)))
    }

    @Test func paletteOffersEachFileButTemplates() throws {
        var state = CatalogState(workspaces: try set())
        state.vault = VaultCatalogState(isOpen: false, files: [env, production, template])

        let found = CommandCatalog.commands(for: state, keymap: .standard, layouts: .standard, texts: .spanish)
            .filter { $0.id.migratedEnvFile != nil }

        #expect(found.map(\.title) == ["Migrar .env al baúl", "Migrar .env.production al baúl"])
        #expect(found.map(\.subtitle) == ["6 variables · default", "4 variables · production"])
        #expect(found.first?.id.migratedEnvFile == "/r/acme/.env")
        #expect(CommandID.vaultToggle.migratedEnvFile == nil)
    }

    @Test func emptyViewListsTheFilesToMigrate() {
        var input = VaultPanelInput(
            project: ProjectKey(path: "/r/acme"), displayPath: "~/r/acme", isOpen: true, expiresAt: nil, secrets: [],
            now: Date())
        input.files = [env, template]

        let screen = VaultPanel.screen(input, texts: .spanish)

        guard case .empty(_, _, let files, _) = screen.body else { Issue.record("not empty"); return }
        #expect(
            files == [
                .migrate(path: "/r/acme/.env", title: "Migrar .env al baúl", detail: "6 variables · default"),
                .template(title: ".env.example", detail: "plantilla · no se migra"),
            ])
        #expect(screen.keys.map(\.label) == ["elegir", "migrar", "añadir", "cerrar"])
        #expect(VaultPanelRow.migrate(path: "", title: "", detail: "").isSelectable)
        #expect(!VaultPanelRow.template(title: "", detail: "").isSelectable)
    }

    private func preview(git: Bool = false) -> MigrationPreview {
        MigrationPreview(
            path: "/r/acme/.env", project: ProjectKey(path: "/r/acme"), environment: .standard,
            names: ["DATABASE_URL", "PIN", "SITE"].compactMap(SecretName.init),
            expansions: ["POOL_URL"].compactMap(SecretName.init), tooShort: ["PIN"].compactMap(SecretName.init),
            isInGitHistory: git)
    }

    @Test func cardNamesEachVariableAndItsReference() {
        let card = MigrationCard.make(
            preview(), state: MigrationCardState(excluded: Set(["SITE"].compactMap(SecretName.init))),
            context: .init(displayPath: "~/r/acme", texts: .spanish))

        #expect(card.title == "Migrar .env al baúl")
        #expect(card.subtitle == "~/r/acme · 3 variables · entorno default")
        #expect(
            card.rows == [
                MigrationCard.Row(name: "DATABASE_URL", detail: "smalti://default/DATABASE_URL", isIncluded: true),
                MigrationCard.Row(name: "PIN", detail: "smalti://default/PIN", isIncluded: true),
                MigrationCard.Row(name: "SITE", detail: "se queda en el archivo", isIncluded: false),
            ])
        #expect(card.keys.map(\.label) == ["migrar con Touch ID", "excluir", "entorno", "cancelar"])
    }

    @Test func notesWarnOfGitShortValuesAndExpansions() {
        let card = MigrationCard.make(
            preview(git: true), state: MigrationCardState(),
            context: .init(displayPath: "~/r/acme", texts: .spanish))

        #expect(
            card.notes == [
                MigrationCard.Note(
                    text:
                        "Este archivo está en el historial de git: los valores siguen en .git. Cambia esas credenciales.",
                    isWarning: true),
                MigrationCard.Note(text: "PIN es demasiado corto para enmascararlo en la salida.", isWarning: true),
                MigrationCard.Note(text: "POOL_URL usa $VARIABLE y se queda en el archivo.", isWarning: false),
            ])
    }

    @Test func anExcludedShortValueIsNoLongerWarned() {
        let card = MigrationCard.make(
            preview(), state: MigrationCardState(excluded: Set(["PIN"].compactMap(SecretName.init))),
            context: .init(displayPath: "~/r/acme", texts: .spanish))

        #expect(!card.notes.contains { $0.text.contains("PIN") })
    }

    @Test func anotherEnvironmentChangesTheReferences() {
        let card = MigrationCard.make(
            preview(), state: MigrationCardState(environment: VaultEnvironment("staging")),
            context: .init(displayPath: "~/r/acme", texts: .spanish))

        #expect(card.subtitle.hasSuffix("entorno staging"))
        #expect(VaultPanelTexts.spanish.notices.newEnvironment == "entorno al que migrar (default, production…)")
        #expect(card.rows.first?.detail == "smalti://staging/DATABASE_URL")
    }

    @Test func doneSaysHowManyAndRemindsOnce() {
        #expect(
            MigrationCard.done(5, file: ".env", isFirst: false, texts: .spanish)
                == "5 secretos de .env están en el baúl")
        #expect(
            MigrationCard.done(1, file: ".env", isFirst: true, texts: .spanish)
                == "1 secreto de .env está en el baúl. El baúl es ahora la única copia de esos secretos. "
                + "Exporta una copia de recuperación desde ⌘K por si cambias de Mac.")
    }
}
