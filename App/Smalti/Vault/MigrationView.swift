import AppKit
import SmaltiCore

/// F11's migration card (`docs/specs/F11-assets/mockup.html?view=migrate`): F7.5's card at the bottom of the
/// focused pane, one checkbox per variable with its reference, the notes (git and short values in the waiting amber)
/// and the keys. Names only: the card never receives a value.
@MainActor
final class MigrationView: NSView, NSTextFieldDelegate {
    private let theme: Theme
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let rows = NSStackView()
    private let notes = NSStackView()
    private let keys = NSStackView()
    private var field: NSTextField?
    var onKey: ((VaultPanelView.Key) -> Void)?
    var onSubmit: ((String) -> Void)?
    var onCancelField: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    init(theme: Theme) {
        self.theme = theme
        super.init(frame: .zero)
        let card = theme.approvalCard
        wantsLayer = true
        layer?.cornerRadius = card.cornerRadius
        layer?.borderWidth = theme.chrome.hairlineWidth
        layer?.borderColor = card.border.nsColor.cgColor
        layer?.backgroundColor = card.background.nsColor.cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = Float(card.shadowOpacity)
        // CSS blur radius is twice the Core Animation radius; y grows down in CSS and up here.
        layer?.shadowRadius = card.shadowRadius / 2
        layer?.shadowOffset = CGSize(width: 0, height: -card.shadowOffsetY)
        layoutAll()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("smalti.vault.migration")
    }

    @available(*, unavailable, message: "Built in code only")
    required init?(coder: NSCoder) { nil }

    private func layoutAll() {
        let tokens = theme.vault.migration
        title.font = theme.interfaceFont(size: tokens.titleSize, weight: theme.timeline.titleWeight)
        title.textColor = theme.text.title.nsColor
        title.setAccessibilityIdentifier("smalti.vault.migration.title")
        subtitle.font = theme.interfaceFont(size: tokens.subtitleSize)
        subtitle.textColor = theme.text.secondary.nsColor
        subtitle.lineBreakMode = .byTruncatingHead
        subtitle.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let top = NSStackView(views: [title, VaultRowView.spacer(), KbdView("esc", theme: theme)])
        let header = NSStackView(views: [top, subtitle])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = tokens.headerGap
        header.edgeInsets = NSEdgeInsets(
            top: tokens.headerTop, left: tokens.headerLeading, bottom: tokens.headerBottom, right: tokens.headerLeading)
        for stack in [rows, notes] {
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 0
        }
        notes.spacing = tokens.noteMargin - tokens.notePaddingVertical
        // Each note sits inside the card's margins (the board), not against its edge.
        notes.alignment = .centerX
        keys.spacing = theme.timeline.footerGap
        keys.setClippingResistancePriority(.defaultLow, for: .horizontal)
        keys.edgeInsets = NSEdgeInsets(top: 0, left: theme.timeline.padding, bottom: 0, right: theme.timeline.padding)
        let stack = NSStackView(views: [header, rows, notes, keys])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.setCustomSpacing(tokens.headerBottom, after: rows)
        stack.setCustomSpacing(tokens.noteMargin, after: notes)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        for view in [header, rows, notes, keys] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        top.widthAnchor.constraint(equalTo: header.widthAnchor, constant: -2 * tokens.headerLeading).isActive = true
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            keys.heightAnchor.constraint(equalToConstant: theme.timeline.footerHeight),
        ])
    }

    /// Paints the card; `selected` is the chosen variable, `field` asks for another environment.
    func show(_ card: MigrationCard, selected: Int, field: VaultPanelView.Field?) {
        title.stringValue = card.title
        subtitle.stringValue = card.subtitle
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, row) in card.rows.enumerated() {
            let view = self.row(row, isSelected: index == selected)
            rows.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        }
        notes.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for note in card.notes {
            let view = self.note(note)
            notes.addArrangedSubview(view)
            view.widthAnchor.constraint(
                equalTo: notes.widthAnchor, constant: -2 * theme.vault.migration.noteMargin
            ).isActive = true
        }
        showKeys(field == nil ? card.keys : VaultPanelTexts.current.editKeys)
        if let field { showField(field) } else { self.field = nil }
    }

    private func row(_ row: MigrationCard.Row, isSelected: Bool) -> NSView {
        let tokens = theme.vault.migration
        let name = ObservatoryText.number(
            row.name,
            .init(size: theme.vault.nameSize, color: row.isIncluded ? theme.text.title : theme.text.secondary),
            theme: theme)
        if !row.isIncluded {
            name.attributedStringValue = NSAttributedString(
                string: row.name,
                attributes: [
                    .font: theme.monospacedFont(size: theme.vault.nameSize),
                    .foregroundColor: theme.text.secondary.nsColor,
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                ])
        }
        let detail = ObservatoryText.number(
            row.detail, .init(size: tokens.referenceSize, color: theme.text.secondary), theme: theme)
        detail.lineBreakMode = .byTruncatingHead
        detail.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let content = NSStackView(views: [checkbox(row.isIncluded), name, VaultRowView.spacer(), detail])
        content.spacing = theme.vault.rowGap
        content.edgeInsets = NSEdgeInsets(top: 0, left: tokens.rowLeading, bottom: 0, right: tokens.rowTrailing)
        let view = SelectableRow(content: content, isSelected: isSelected, theme: theme, inset: false)
        view.heightAnchor.constraint(equalToConstant: tokens.rowHeight).isActive = true
        view.setAccessibilityIdentifier("smalti.vault.migration.row.\(row.name)")
        view.setAccessibilityLabel(row.name)
        view.setAccessibilityValue(row.detail)
        return view
    }

    private func checkbox(_ isOn: Bool) -> NSView {
        let tokens = theme.vault.migration
        let box = NSTextField(labelWithString: isOn ? "✓" : "")  // strings-catalog: keep
        box.alignment = .center
        box.font = theme.interfaceFont(size: tokens.checkMarkSize, weight: tokens.checkMarkWeight)
        box.textColor = theme.window.background.nsColor
        box.wantsLayer = true
        box.layer?.cornerRadius = tokens.checkboxRadius
        box.layer?.borderWidth = tokens.checkboxBorder
        box.layer?.borderColor = (isOn ? tokens.checked : theme.text.primary).nsColor.cgColor
        box.layer?.backgroundColor = isOn ? tokens.checked.nsColor.cgColor : NSColor.clear.cgColor
        box.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            box.widthAnchor.constraint(equalToConstant: tokens.checkbox),
            box.heightAnchor.constraint(equalToConstant: tokens.checkbox),
        ])
        return box
    }

    private func note(_ note: MigrationCard.Note) -> NSView {
        let tokens = theme.vault.migration
        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = tokens.noteDot / 2
        dot.layer?.backgroundColor = (note.isWarning ? theme.vault.warning : theme.vault.stopped).nsColor.cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: tokens.noteDot),
            dot.heightAnchor.constraint(equalToConstant: tokens.noteDot),
        ])
        let text = NSTextField(wrappingLabelWithString: note.text)
        text.font = theme.interfaceFont(size: tokens.subtitleSize)
        text.textColor = theme.text.primary.nsColor
        text.setContentCompressionResistancePriority(.required, for: .vertical)
        text.preferredMaxLayoutWidth =
            tokens.width - 2 * (tokens.noteMargin + tokens.notePaddingHorizontal) - tokens.noteDot - tokens.noteGap
        // Plain constraints, not a stack's insets: the box keeps its padding around a wrapping label.
        let box = NSView()
        text.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(dot)
        box.addSubview(text)
        let font = text.font ?? theme.interfaceFont(size: tokens.subtitleSize)
        let lineMiddle = (font.ascender - font.descender) / 2
        NSLayoutConstraint.activate([
            text.topAnchor.constraint(equalTo: box.topAnchor, constant: tokens.notePaddingVertical),
            text.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -tokens.notePaddingVertical),
            text.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: tokens.noteGap),
            text.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -tokens.notePaddingHorizontal),
            dot.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: tokens.notePaddingHorizontal),
            dot.centerYAnchor.constraint(equalTo: text.topAnchor, constant: lineMiddle),
        ])
        box.wantsLayer = true
        box.layer?.cornerRadius = tokens.noteRadius
        box.layer?.borderWidth = theme.chrome.hairlineWidth
        box.layer?.borderColor = (note.isWarning ? tokens.warningBorder : tokens.noteBorder).nsColor.cgColor
        box.layer?.backgroundColor = (note.isWarning ? tokens.warningBackground : tokens.noteBackground).nsColor.cgColor
        text.setAccessibilityIdentifier("smalti.vault.migration.note")
        return box
    }

    private func showKeys(_ hints: [VaultKeyHint]) {
        keys.views.forEach(keys.removeView)
        for hint in hints {
            let label = ObservatoryText.label(
                hint.label, .init(size: theme.timeline.smallFontSize, color: theme.text.secondary), theme: theme)
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
            label.setContentHuggingPriority(.required, for: .horizontal)
            let pair = NSStackView(views: [KbdView(hint.key, theme: theme), label])
            pair.spacing = theme.timeline.footerKeyGap
            pair.setHuggingPriority(.required, for: .horizontal)
            keys.addView(pair, in: .leading)
        }
    }

    private func showField(_ request: VaultPanelView.Field) {
        let input = NSTextField()
        input.font = theme.monospacedFont(size: theme.vault.valueSize)
        input.textColor = theme.text.title.nsColor
        input.placeholderString = request.prompt
        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.delegate = self
        input.setAccessibilityIdentifier("smalti.vault.field")
        let box = TimelineParts.searchBox(input, theme: theme)
        let row = NSStackView(views: [box])
        row.edgeInsets = NSEdgeInsets(
            top: theme.vault.migration.fieldPaddingVertical, left: theme.vault.migration.rowLeading,
            bottom: theme.vault.migration.fieldPaddingVertical, right: theme.vault.migration.rowTrailing)
        rows.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        field = input
        window?.makeFirstResponder(input)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            onSubmit?(field?.stringValue ?? "")
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onCancelField?()
            return true
        default: return false
        }
    }

    override func keyDown(with event: NSEvent) {
        guard let key = VaultPanelView.key(for: event) else { return super.keyDown(with: event) }
        // The ↵ that opened the card from ⌘K, held, must not migrate it unseen (review 2, I4).
        if key.accepts(isRepeat: event.isARepeat) { onKey?(key) }
    }
}
