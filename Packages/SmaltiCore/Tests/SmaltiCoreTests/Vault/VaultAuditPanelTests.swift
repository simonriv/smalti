import Foundation
import SmaltiCore
import Testing

/// Spec F11 (C10) and the mockup's audit tab: the project's launches of the last 90 days, newest first, names only.
@Suite("Vault audit panel")
struct VaultAuditPanelTests {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)
    private let project = ProjectKey(path: "/Users/s/dev/acme")
    private let utc = TimeZone(identifier: "UTC")!

    private func entry(
        _ secondsAgo: TimeInterval, outcome: VaultAuditEntry.Outcome = .granted, end: VaultRunEnd? = nil,
        hasAgent: Bool = false
    ) -> VaultAuditEntry {
        VaultAuditEntry(
            id: UUID(), date: now.addingTimeInterval(-secondsAgo), project: project,
            references: ["smalti://default/DATABASE_URL", "smalti://default/STRIPE_KEY"], pane: "api · 1",
            program: "npm", arguments: "test -- refund", hasAgent: hasAgent, outcome: outcome, end: end)
    }

    private func audit(_ entries: [VaultAuditEntry]) -> (VaultPanelScreen, [VaultAuditRow]) {
        let input = VaultPanelInput(
            project: project, displayPath: "~/dev/acme", isOpen: true, expiresAt: nil, secrets: [], now: now)
        let screen = VaultPanel.audit(entries, input: input, texts: .spanish, timeZone: utc)
        guard case .audit(let rows) = screen.body else { return (screen, []) }
        return (screen, rows)
    }

    @Test func newestFirstWithTimeProgramAndNames() {
        let (_, rows) = audit([entry(3600), entry(60, end: VaultRunEnd(exitStatus: 0, signal: nil, replacements: 2))])

        #expect(rows.count == 2)
        #expect(rows.first?.time == "03:32:20")
        #expect(rows.first?.program == "npm test -- refund")
        #expect(rows.first?.names == "default/DATABASE_URL · default/STRIPE_KEY")
    }

    @Test func tagsSayPaneWhoExitAndMasking() {
        let (_, rows) = audit([
            entry(1, end: VaultRunEnd(exitStatus: 1, signal: nil, replacements: 2), hasAgent: true)
        ])

        #expect(
            rows.first?.tags == [
                .init("api · 1"), .init("agente"), .init("salida 1", isError: true), .init("enmascarado 2 veces"),
            ])
    }

    @Test func aPersonsRunStoppedByASignal() {
        let (_, rows) = audit([entry(1, end: VaultRunEnd(exitStatus: nil, signal: 2, replacements: 1))])

        #expect(
            rows.first?.tags == [
                .init("api · 1"), .init("persona"), .init("salida SIGINT"), .init("enmascarado 1 vez"),
            ])
    }

    @Test func aDenialSaysWhyAndNamesNothing() {
        let (_, rows) = audit([entry(1, outcome: .denied("untrustedCaller"))])

        #expect(rows.first?.names == "—")
        #expect(rows.first?.tags == [.init("api · 1"), .init("denegado: no es el smalti de Smalti", isError: true)])
    }

    @Test func anUnknownDenialShowsItsCode() {
        let (_, rows) = audit([entry(1, outcome: .denied("tampered"))])

        #expect(rows.first?.tags.last == .init("denegado: tampered", isError: true))
    }

    @Test func olderThanNinetyDaysIsLeftOut() {
        let (_, rows) = audit([entry(91 * 86_400), entry(89 * 86_400)])

        #expect(rows.count == 1)
    }

    @Test func subtitleCountsLaunchesAndDenials() {
        let (screen, _) = audit([entry(1), entry(2, outcome: .denied("cancelled")), entry(3)])

        #expect(screen.subtitle == "~/dev/acme · repo principal y sus worktrees · 3 lanzamientos · 1 denegado")
        #expect(screen.keys.map(\.label) == ["elegir", "copiar fila", "secretos", "cerrar"])
    }

    @Test func aRowCopiesAsOneLine() {
        let (_, rows) = audit([entry(60, end: VaultRunEnd(exitStatus: 0, signal: nil, replacements: 0))])

        #expect(
            rows.first?.copyText
                == "03:32:20  npm test -- refund  default/DATABASE_URL · default/STRIPE_KEY  api · 1 · persona · salida 0 · enmascarado 0 veces"
        )
    }

    @Test func aTagIsNotAnErrorUnlessSaid() {
        #expect(!VaultAuditTag("api · 1").isError)
    }
}
