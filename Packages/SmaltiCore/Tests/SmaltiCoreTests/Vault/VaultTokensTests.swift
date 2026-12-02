import SmaltiCore
import Testing

/// The vault panel's measures and colours, from `docs/specs/F11-assets/mockup.html`.
@Suite("VaultTokens")
struct VaultTokensTests {
    private let theme = Theme.obsidian

    @Test func measuresOfTheMockup() {
        #expect(theme.vault.rowHeight == 34)
        #expect(theme.vault.addHeight == 30)
        #expect(theme.vault.nameSize == 12)
        #expect(theme.vault.valueSize == 11.5)
        #expect(theme.vault.tagHeight == 18)
    }

    @Test func timesOfTheSpec() {
        #expect(theme.vault.revealSeconds == 10)
        #expect(theme.vault.clipboardSeconds == 30)
    }

    @Test(arguments: ThemeID.allCases)
    func everyThemeUsesItsStateColours(id: ThemeID) {
        let theme = ThemeCatalog.theme(id)

        #expect(theme.vault.warning == theme.agent.waiting)
        #expect(theme.vault.error == theme.agent.failed)
        #expect(theme.vault.selection == theme.focus.glow)
        #expect(theme.vault.surface == theme.window.background.withAlpha(0.97))
    }
}
