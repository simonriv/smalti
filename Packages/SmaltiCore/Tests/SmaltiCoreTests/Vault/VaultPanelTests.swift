import Foundation
import SmaltiCore
import Testing

/// Spec F11 «Panel del baúl» and its mockup (`docs/specs/F11-assets/mockup.html`): what the panel shows.
@Suite("Vault panel")
struct VaultPanelTests {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)
    private let project = ProjectKey(path: "/Users/s/dev/acme")

    private func summary(
        _ text: String, changedDaysAgo days: Double, usedMinutesAgo minutes: Double? = nil,
        isMaskable: Bool = true
    ) -> SecretSummary {
        SecretSummary(
            reference: SecretReference(parsing: text)!, changedAt: now.addingTimeInterval(-days * 86_400),
            lastUsedAt: minutes.map { now.addingTimeInterval(-$0 * 60) }, isMaskable: isMaskable)
    }

    private func input(_ secrets: [SecretSummary] = [], isOpen: Bool = true) -> VaultPanelInput {
        VaultPanelInput(
            project: project, displayPath: "~/dev/acme", isOpen: isOpen,
            expiresAt: isOpen ? now.addingTimeInterval(7 * 60 + 30) : nil, secrets: secrets, now: now)
    }

    private func rows(_ screen: VaultPanelScreen) -> [VaultPanelRow] {
        guard case .rows(let rows) = screen.body else { return [] }
        return rows
    }

    private func secretRows(_ screen: VaultPanelScreen) -> [VaultSecretRow] {
        rows(screen).compactMap { if case .secret(let row) = $0 { row } else { nil } }
    }

    @Test func headerNamesTheProjectAndWhenItCloses() {
        let screen = VaultPanel.screen(input([summary("smalti://default/A", changedDaysAgo: 1)]), texts: .spanish)

        #expect(screen.name == "acme")
        #expect(screen.status == "Abierto · se cierra en 8 min")
        #expect(screen.subtitle == "~/dev/acme · repo principal y sus worktrees · 1 secreto")
    }

    @Test func aVaultWithoutDeadlineIsJustOpen() {
        var open = input([summary("smalti://default/A", changedDaysAgo: 1)])
        open.expiresAt = nil

        #expect(VaultPanel.screen(open, texts: .spanish).status == "Abierto")
    }

    @Test func closedVaultShowsTheLockedViewAndItsKeys() {
        let screen = VaultPanel.screen(input(isOpen: false), texts: .spanish)

        #expect(screen.status == "Cerrado")
        #expect(!screen.isOpen)
        #expect(screen.subtitle == "~/dev/acme · repo principal y sus worktrees")
        guard case .locked(let title, _) = screen.body else { Issue.record("not locked"); return }
        #expect(title == "El baúl está cerrado")
        #expect(screen.keys.map(\.label) == ["abrir con Touch ID", "cerrar"])
    }

    /// Review 2 (M10): the locked view says the configured time, and 0 (never stays open) says so.
    @Test(arguments: [(30, "se cierra a los 30 min,"), (0, "no queda abierto,")])
    func lockedViewSaysTheConfiguredTime(minutes: Int, says: String) {
        var closed = input(isOpen: false)
        closed.unlockMinutes = minutes

        guard case .locked(_, let text) = VaultPanel.screen(closed, texts: .spanish).body else {
            Issue.record("not locked")
            return
        }
        #expect(text.contains(says), "\(text)")
        #expect(VaultPanelTexts.english.lockedBody(["closes": "x"]).contains("x,"))
    }

    /// The header's lock icon: open for the empty view and for the list.
    @Test func openScreensSayOpen() {
        let empty = VaultPanel.screen(input(), texts: .spanish)
        let listed = VaultPanel.screen(input([summary("smalti://default/A", changedDaysAgo: 1)]), texts: .spanish)

        #expect(empty.isOpen)
        #expect(listed.isOpen)
    }

    @Test func noSecretsIsTheEmptyViewWithAnAddRow() {
        let screen = VaultPanel.screen(input(), texts: .spanish)

        guard case .empty(let title, _, _, let add) = screen.body else { Issue.record("not empty"); return }
        #expect(title == "acme no tiene secretos en el baúl")
        #expect(add == .add(environment: "default", title: "Añadir en default"))
    }

    @Test func environmentsAreSectionsWithDefaultFirstAndAnAddRowEach() {
        let screen = VaultPanel.screen(
            input([
                summary("smalti://dev/B", changedDaysAgo: 1), summary("smalti://default/A", changedDaysAgo: 1),
                summary("smalti://default/C", changedDaysAgo: 1),
            ]), texts: .spanish)

        #expect(
            rows(screen).map(\.kind) == [
                "env default 2", "secret A", "secret C", "add default", "env dev 1", "secret B", "add dev",
            ])
    }

    @Test func aSecretSaysWhenItChangedAndWasUsed() throws {
        let screen = VaultPanel.screen(
            input([
                summary("smalti://default/A", changedDaysAgo: 3, usedMinutesAgo: 2),
                summary("smalti://default/B", changedDaysAgo: 14),
            ]), texts: .spanish)

        let rows = secretRows(screen)
        #expect(rows.map(\.changed) == ["cambiado hace 3 días", "cambiado hace 14 días"])
        #expect(rows.map(\.used) == ["usado hace 2 min", "sin usar"])
        #expect(rows.allSatisfy { $0.value == "••••••••••••" && !$0.isRevealed })
    }

    @Test func aShortSecretWarns() {
        let screen = VaultPanel.screen(
            input([summary("smalti://default/PIN", changedDaysAgo: 1, isMaskable: false)]), texts: .spanish)

        #expect(secretRows(screen).first?.warning == "demasiado corto para enmascararlo en la salida")
    }

    @Test func aRevealedSecretShowsItsValueAndItsCountdown() {
        var revealed = input([summary("smalti://default/A", changedDaysAgo: 1)])
        revealed.revealed = RevealedSecret(
            secret: .init(project, SecretReference(parsing: "smalti://default/A")!), value: "postgres://h",
            until: now + 7.2)

        let row = secretRows(VaultPanel.screen(revealed, texts: .spanish)).first

        #expect(row?.value == "postgres://h")
        #expect(row?.isRevealed == true)
        #expect(row?.hides == "se oculta en 8 s")
    }

    /// Review 2 (M6): a value revealed in one project never shows in another project's row of the same name.
    @Test func aRevealFromAnotherProjectIsHidden() {
        var revealed = input([summary("smalti://default/A", changedDaysAgo: 1)])
        revealed.revealed = RevealedSecret(
            secret: .init(ProjectKey(path: "/elsewhere"), SecretReference(parsing: "smalti://default/A")!),
            value: "postgres://h", until: now + 7)

        #expect(secretRows(VaultPanel.screen(revealed, texts: .spanish)).first?.isRevealed == false)
    }

    @Test func anExpiredRevealIsHidden() {
        var revealed = input([summary("smalti://default/A", changedDaysAgo: 1)])
        revealed.revealed = RevealedSecret(
            secret: .init(project, SecretReference(parsing: "smalti://default/A")!), value: "postgres://h", until: now)

        #expect(secretRows(VaultPanel.screen(revealed, texts: .spanish)).first?.isRevealed == false)
    }

    @Test func missingProjectsGoLastWithTheReassignHint() {
        var withMissing = input([summary("smalti://default/A", changedDaysAgo: 1)])
        withMissing.missing = [
            MissingVaultProject(key: ProjectKey(path: "/Users/s/old/shop"), path: "~/old/shop", count: 3)
        ]

        let tail = rows(VaultPanel.screen(withMissing, texts: .spanish)).suffix(2)

        #expect(
            Array(tail) == [
                .otherProjects("Otros proyectos"),
                .missing(title: "~/old/shop · no encontrado", detail: "3 secretos", hint: "⌘K «Reasignar a acme…»"),
            ])
    }

    @Test func onlySecretAndAddRowsAreSelectable() {
        #expect(VaultPanelRow.secret(.init(reference: SecretReference(parsing: "smalti://d/A")!)).isSelectable)
        #expect(VaultPanelRow.add(environment: "d", title: "x").isSelectable)
        #expect(!VaultPanelRow.environment(name: "d", count: 1).isSelectable)
        #expect(!VaultPanelRow.otherProjects("x").isSelectable)
        #expect(!VaultPanelRow.missing(title: "", detail: "", hint: "").isSelectable)
    }

    @Test func secretKeysAsInTheMockup() {
        let screen = VaultPanel.screen(input([summary("smalti://default/A", changedDaysAgo: 1)]), texts: .spanish)

        #expect(screen.keys.map(\.key) == ["↵", "espacio", "⌘C", "⌘⌫", "⇥", "esc"])
        #expect(screen.keys.map(\.label) == ["cambiar", "revelar", "copiar", "borrar", "auditoría", "cerrar"])
    }

    @Test func englishTexts() {
        let screen = VaultPanel.screen(input([summary("smalti://default/A", changedDaysAgo: 3)]), texts: .english)

        #expect(screen.status == "Open · closes in 8 min")
        #expect(secretRows(screen).first?.changed == "changed 3 days ago")
        #expect(screen.keys.first?.label == "change")
    }
}

extension VaultPanelRow {
    /// A compact name of the row for order assertions.
    fileprivate var kind: String {
        switch self {
        case .environment(let name, let count): "env \(name) \(count)"
        case .secret(let row): "secret \(row.reference.name.raw)"
        case .add(let environment, _): "add \(environment)"
        case .otherProjects: "other"
        case .missing(let title, _, _): "missing \(title)"
        case .migrate(let path, _, _): "migrate \(path)"
        case .template(let title, _): "template \(title)"
        }
    }
}

/// What the panel's footer says when something fails or is done.
@Suite("Vault panel messages")
struct VaultPanelMessagesTests {
    @Test(arguments: [
        (VaultError.cancelled, "Se canceló Touch ID."),
        (.screenLocked, "La pantalla está bloqueada."),
        (.disabled, "El baúl está desactivado ([vault] enabled = false)."),
        (.weakPassphrase, "La frase debe tener al menos 12 caracteres."),
        (.wrongPassphrase, "La frase no abre esta copia de recuperación."),
        (.unreadable(operation: "write vault", cause: "disk full"), "No se pudo: write vault: disk full."),
        (.tampered, "No se pudo: tampered."),
        // Final review: the migration's own refusals say what to do, not their code.
        (.fileChanged("/r/.env"), "El archivo cambió desde que se abrió la confirmación. Vuelve a abrirla."),
        (
            .valuesStillInFile(["TOKEN"]),
            "El valor de TOKEN sigue escrito en otra parte del archivo (¿un comentario?). Bórralo y vuelve a intentarlo."
        ),
        (
            .alreadyInVault(["DATABASE_URL", "TOKEN"]),
            "DATABASE_URL, TOKEN ya están en el baúl con otro valor: cambia el entorno (⇥) o exclúyelas."
        ),
    ])
    func messages(error: VaultError, text: String) {
        #expect(VaultPanelTexts.spanish.message(for: error) == text)
    }

    @Test func englishMessage() {
        #expect(VaultPanelTexts.english.message(for: .cancelled) == "Touch ID was cancelled.")
    }
}

/// Review 2 (I4): a held key repeats only the arrows; ↵, space, ⌘⌫, ⌘C, ⇥ and esc act once per press.
@Suite("Vault panel keys")
struct VaultPanelKeyTests {
    @Test(arguments: VaultPanelKey.allCases)
    func onlyTheArrowsRepeat(key: VaultPanelKey) {
        #expect(key.accepts(isRepeat: false))
        #expect(key.accepts(isRepeat: true) == (key == .up || key == .down))
    }
}
