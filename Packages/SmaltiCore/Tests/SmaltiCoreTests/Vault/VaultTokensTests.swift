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

    /// T13: the migration card (`mockup.html?view=migrate`): F7.5's card, 28 pt rows with a 13 pt checkbox, notes.
    @Test func migrationCardOfTheMockup() {
        let card = theme.vault.migration
        #expect(card.rowHeight == 28)
        #expect(card.checkbox == 13)
        #expect(card.checkboxRadius == 3)
        #expect(card.noteRadius == 8)
        // Review 2 (M9): the card's every measure is a token.
        #expect(card.headerLeading == 14)
        #expect(card.checkMarkSize == 9)
        #expect(card.checkMarkWeight == 700)
        #expect(card.noteGap == 8)
        #expect(card.fieldPaddingVertical == 4)
        #expect(card.width == theme.approvalCard.maximumWidth)
        #expect(card.warningBorder == theme.agent.waiting.withAlpha(0.45))
        #expect(card.warningBackground == theme.agent.waiting.withAlpha(0.07))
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
