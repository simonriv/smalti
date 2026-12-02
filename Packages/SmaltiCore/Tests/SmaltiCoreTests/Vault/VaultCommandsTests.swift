import Foundation
import SmaltiCore
import Testing

/// Spec F11 (C14): the vault's commands in the keymap and ⌘K.
@Suite("Vault commands")
struct VaultCommandsTests {
    private func set() throws -> WorkspaceSet {
        let root = try WorkingDirectory(path: "/tmp/acme")
        return WorkspaceSet(
            first: Workspace.empty(name: "acme", rootDirectory: root, layout: DwindleLayout())
                .adding(Pane(id: PaneID(), workingDirectory: root)))
    }

    private func commands(_ vault: VaultCatalogState?, texts: CommandTexts = .spanish) throws -> [Command] {
        var state = CatalogState(workspaces: try set())
        state.vault = vault
        return CommandCatalog.commands(for: state, keymap: .standard, layouts: .standard, texts: texts)
    }

    @Test func panelShortcutIsShiftCommandB() throws {
        #expect(Keymap.standard.chord(for: .vaultToggle) == (try KeyChord.parse("cmd+shift+b")))
    }

    @Test func everyVaultCommandIsStandard() {
        #expect(CommandID.vault.allSatisfy(CommandID.allStandard.contains))
    }

    @Test func closedVaultOffersPanelAndRecoveryButNotClose() throws {
        let ids = try commands(VaultCatalogState(isOpen: false)).map(\.id)

        #expect(ids.contains(.vaultToggle))
        #expect(ids.contains(.vaultExport))
        #expect(ids.contains(.vaultImport))
        #expect(!ids.contains(.vaultClose))
    }

    @Test func openVaultOffersClose() throws {
        let titles = try commands(VaultCatalogState(isOpen: true)).filter { CommandID.vault.contains($0.id) }

        #expect(titles.first { $0.id == .vaultClose }?.title == "Cerrar el baúl")
        #expect(titles.first { $0.id == .vaultToggle }?.title == "Baúl de secretos…")
    }

    @Test func noVaultStateNoVaultCommands() throws {
        #expect(!(try commands(nil)).contains { CommandID.vault.contains($0.id) })
    }

    @Test func missingProjectOffersReassignToTheCurrentOne() throws {
        let gone = ProjectKey(path: "/Users/s/old/shop")
        let state = VaultCatalogState(isOpen: true, missing: [gone], current: "acme")

        let reassign = try commands(state).first { $0.id == .vaultReassign(gone) }

        #expect(reassign?.title == "Reasignar a acme…")
        #expect(reassign?.subtitle == "/Users/s/old/shop")
        #expect(reassign?.isCurrent == false)
        #expect(CommandID.vaultReassign(gone).reassignedVaultProject == gone)
        #expect(CommandID.vaultToggle.reassignedVaultProject == nil)
    }

    /// A migratable file is offered, not marked current.
    @Test func migrateCommandIsNotCurrent() throws {
        let state = VaultCatalogState(
            isOpen: true, current: "acme",
            files: [MigratableEnvFile(path: "/tmp/acme/.env", variables: 2, environment: "default")])

        let migrate = try commands(state).first { $0.id == .vaultMigrate("/tmp/acme/.env") }

        #expect(migrate?.isCurrent == false)
    }

    @Test func withoutACurrentProjectNothingToReassign() throws {
        let state = VaultCatalogState(isOpen: true, missing: [ProjectKey(path: "/x/shop")], current: nil)

        #expect(!(try commands(state)).contains { $0.id.reassignedVaultProject != nil })
    }

    @Test func englishTitles() throws {
        let found = try commands(VaultCatalogState(isOpen: true), texts: .english)

        #expect(found.first { $0.id == .vaultToggle }?.title == "Secrets Vault…")
        #expect(found.first { $0.id == .vaultExport }?.title == "Export Recovery Copy…")
    }
}
