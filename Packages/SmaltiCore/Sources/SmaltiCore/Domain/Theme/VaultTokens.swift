/// F11: the vault panel (`docs/specs/F11-assets/mockup.html`), the timeline's 480 pt panel with its own rows. The
/// card's size, header and footer come from `TimelineTokens`.
public struct VaultTokens: Equatable, Sendable {
    public let rowHeight = 34.0
    public let rowPaddingVertical = 5.0
    public let rowLeading = 16.0
    public let rowGap = 10.0
    public let addHeight = 30.0
    public let nameSize = 12.0
    public let valueSize = 11.5
    public let whenSize = 11.0
    public let labelSize = 10.5
    public let labelTracking = 0.06
    public let environmentPaddingTop = 10.0
    public let environmentPaddingBottom = 4.0
    public let projectPaddingVertical = 10.0
    public let projectGap = 3.0
    public let projectNameSize = 13.0
    public let pathSize = 11.5
    public let warningDot = 6.0
    public let warningGap = 5.0
    public let auditPaddingVertical = 8.0
    public let auditGap = 3.0
    public let tagHeight = 18.0
    public let tagPadding = 6.0
    public let tagRadius = 5.0
    public let tagGap = 6.0
    public let emptyPaddingVertical = 26.0
    public let emptyPaddingHorizontal = 22.0
    public let lockIconSize = 20.0
    /// Spec F11: a revealed value hides after 10 s; a copied one leaves the clipboard after 30 s.
    public let revealSeconds = 10
    public let clipboardSeconds = 30
    /// ⌘⌫ asks for a second ⌘⌫ within this time.
    public let deleteConfirmSeconds = 4

    public let surface: RGBAColor
    public let selection: RGBAColor
    public let warning: RGBAColor
    public let error: RGBAColor
    public let stopped: RGBAColor
    public let tagBackground: RGBAColor
    public let migration: VaultMigrationTokens

    init(theme: Theme) {
        surface = theme.window.background.withAlpha(0.97)
        selection = theme.focus.glow
        warning = theme.agent.waiting
        error = theme.agent.failed
        stopped = theme.agent.stopped
        tagBackground = theme.kbd.background
        migration = VaultMigrationTokens(theme: theme)
    }
}

/// The migration card (`mockup.html?view=migrate`): F7.5's approval card (`ApprovalCardTokens`) with a checkbox per
/// variable and its notes; the git warning in the waiting amber.
public struct VaultMigrationTokens: Equatable, Sendable {
    public let rowHeight = 28.0
    public let rowLeading = 16.0
    public let rowTrailing = 14.0
    public let checkbox = 13.0
    public let checkboxRadius = 3.0
    public let checkboxBorder = 1.5
    public let headerTop = 12.0
    public let headerLeading = 14.0
    public let checkMarkSize = 9.0
    public let checkMarkWeight = 700
    public let noteGap = 8.0
    public let fieldPaddingVertical = 4.0
    public let headerBottom = 8.0
    public let headerGap = 3.0
    public let titleSize = 13.0
    public let subtitleSize = 11.5
    public let referenceSize = 11.0
    public let noteRadius = 8.0
    public let noteMargin = 12.0
    public let notePaddingVertical = 7.0
    public let notePaddingHorizontal = 10.0
    public let noteDot = 6.0
    public let width: Double
    public let scrim = RGBAColor(red: 5, green: 6, blue: 9, alpha: 0.30)
    public let noteBackground = RGBAColor(red: 255, green: 255, blue: 255, alpha: 0.035)
    public let noteBorder = RGBAColor(red: 255, green: 255, blue: 255, alpha: 0.07)
    public let warningBorder: RGBAColor
    public let warningBackground: RGBAColor
    public let checked: RGBAColor

    init(theme: Theme) {
        width = theme.approvalCard.maximumWidth
        warningBorder = theme.agent.waiting.withAlpha(0.45)
        warningBackground = theme.agent.waiting.withAlpha(0.07)
        checked = theme.accent
    }
}

extension Theme {
    public var vault: VaultTokens { VaultTokens(theme: self) }
}
