import AppKit
import SmaltiCore

/// The vault panel's rows (`docs/specs/F11-assets/mockup.html`): environment titles, secrets, the add row, missing
/// projects and the audit's launches. Drawn from the domain's rows; a row never holds a value it was not given.
@MainActor
enum VaultRowView {
    static func view(for row: VaultPanelRow, isSelected: Bool, theme: Theme) -> NSView {
        switch row {
        case .environment(let name, let count): environment(name, count: count, theme: theme)
        case .secret(let secret): self.secret(secret, isSelected: isSelected, theme: theme)
        case .add(_, let title): add(title, isSelected: isSelected, theme: theme)
        case .otherProjects(let title): environment(title, count: nil, theme: theme)
        case .missing(let title, let detail, let hint): missing(title, detail: detail, hint: hint, theme: theme)
        case .migrate(_, let title, let detail): file(title, detail: detail, isSelected: isSelected, theme: theme)
        case .template(let title, let detail): file(title, detail: detail, isSelected: false, theme: theme)
        }
    }

    private static func environment(_ name: String, count: Int?, theme: Theme) -> NSView {
        let tokens = theme.vault
        let label = caption(name, theme: theme)
        var views: [NSView] = [label, spacer()]
        if let count {
            views.append(
                ObservatoryText.label(
                    String(count), .init(size: tokens.labelSize, color: theme.text.secondary), theme: theme))
        }
        let stack = NSStackView(views: views)
        stack.edgeInsets = NSEdgeInsets(
            top: tokens.environmentPaddingTop, left: theme.timeline.padding, bottom: tokens.environmentPaddingBottom,
            right: theme.timeline.padding)
        return stack
    }

    /// A `.env*` of the empty view: «Migrar .env al baúl» with «6 variables · default», or a template, muted.
    private static func file(_ title: String, detail: String, isSelected: Bool, theme: Theme) -> NSView {
        let tokens = theme.vault
        let name = ObservatoryText.label(title, .init(size: tokens.nameSize, color: theme.text.title), theme: theme)
        let info = ObservatoryText.label(
            detail, .init(size: tokens.whenSize, color: theme.text.secondary), theme: theme)
        let content = NSStackView(views: [name, spacer(), info])
        content.spacing = tokens.rowGap
        let row = SelectableRow(content: content, isSelected: isSelected, theme: theme)
        row.heightAnchor.constraint(equalToConstant: tokens.rowHeight).isActive = true
        row.setAccessibilityIdentifier("smalti.vault.file")
        row.setAccessibilityLabel(title)
        row.setAccessibilityValue(detail)
        return row
    }

    /// Small capitals with tracking, as `.lbl` in the mockup.
    static func caption(_ text: String, theme: Theme) -> NSTextField {
        let tokens = theme.vault
        let font = theme.interfaceFont(size: tokens.labelSize)
        let label = NSTextField(
            labelWithAttributedString: NSAttributedString(
                string: text.uppercased(),
                attributes: [
                    .font: font, .foregroundColor: theme.text.secondary.nsColor,
                    .kern: tokens.labelTracking * tokens.labelSize,
                ]))
        return label
    }

    private static func secret(_ row: VaultSecretRow, isSelected: Bool, theme: Theme) -> NSView {
        let tokens = theme.vault
        let name = ObservatoryText.number(
            row.reference.name.raw, .init(size: tokens.nameSize, color: theme.text.title), theme: theme)
        name.font = theme.monospacedFont(size: tokens.nameSize)
        name.setContentCompressionResistancePriority(.required, for: .horizontal)
        let value = ObservatoryText.number(
            row.value,
            .init(size: tokens.valueSize, color: row.isRevealed ? theme.text.primary : theme.text.secondary),
            theme: theme)
        value.lineBreakMode = .byTruncatingMiddle
        value.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        value.setContentHuggingPriority(.init(1), for: .horizontal)
        value.setAccessibilityIdentifier("smalti.vault.value")
        let when = NSTextField(labelWithString: row.changed + "\n" + row.used)
        when.font = theme.interfaceFont(size: tokens.whenSize)
        when.textColor = theme.text.secondary.nsColor
        when.alignment = .right
        when.maximumNumberOfLines = 2
        when.setContentCompressionResistancePriority(.required, for: .horizontal)
        let line = NSStackView(views: [name, value, when])
        line.spacing = tokens.rowGap
        var lines: [NSView] = [line]
        if let warning = row.warning { lines.append(note(warning, color: tokens.warning, theme: theme)) }
        if let hides = row.hides { lines.append(note(hides, color: nil, theme: theme)) }
        let stack = column(lines, theme: theme)
        let cell = SelectableRow(content: stack, isSelected: isSelected, theme: theme)
        cell.heightAnchor.constraint(greaterThanOrEqualToConstant: tokens.rowHeight).isActive = true
        cell.setAccessibilityIdentifier("smalti.vault.secret." + row.reference.text)
        cell.setAccessibilityLabel(row.reference.name.raw)
        return cell
    }

    private static func note(_ text: String, color: RGBAColor?, theme: Theme) -> NSView {
        let tokens = theme.vault
        let label = ObservatoryText.label(
            text, .init(size: tokens.whenSize, color: color ?? theme.text.secondary), theme: theme)
        label.setAccessibilityIdentifier(color == nil ? "smalti.vault.hides" : "smalti.vault.warning")
        guard let color else { return label }
        let row = NSStackView(views: [StatusDot(diameter: tokens.warningDot, color: color), label])
        row.spacing = tokens.warningGap
        return row
    }

    private static func add(_ title: String, isSelected: Bool, theme: Theme) -> NSView {
        let tokens = theme.vault
        let label = ObservatoryText.label(
            "+ " + title, .init(size: tokens.nameSize, color: theme.text.ghostText), theme: theme)
        let stack = NSStackView(views: [label, KbdView("↵", theme: theme), spacer()])
        stack.spacing = theme.timeline.headerGap
        let cell = SelectableRow(content: column([stack], theme: theme), isSelected: isSelected, theme: theme)
        cell.heightAnchor.constraint(equalToConstant: tokens.addHeight).isActive = true
        cell.setAccessibilityIdentifier("smalti.vault.add")
        return cell
    }

    private static func missing(_ title: String, detail: String, hint: String, theme: Theme) -> NSView {
        let tokens = theme.vault
        let dot = StatusDot(diameter: theme.header.dotSize, style: theme.statusDot(for: .stopped))
        let label = ObservatoryText.label(title, .init(size: tokens.nameSize, color: theme.text.primary), theme: theme)
        label.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let when = NSTextField(labelWithString: detail + "\n" + hint)
        when.font = theme.interfaceFont(size: tokens.whenSize)
        when.textColor = theme.text.secondary.nsColor
        when.alignment = .right
        when.maximumNumberOfLines = 2
        let line = NSStackView(views: [dot, label, spacer(), when])
        line.spacing = tokens.rowGap
        let cell = SelectableRow(content: column([line], theme: theme), isSelected: false, theme: theme)
        cell.setAccessibilityIdentifier("smalti.vault.missing")
        return cell
    }

    static func audit(_ row: VaultAuditRow, isSelected: Bool, theme: Theme) -> NSView {
        let tokens = theme.vault
        let program = ObservatoryText.number(
            row.program, .init(size: theme.timeline.monoFontSize, color: theme.text.title), theme: theme)
        program.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let time = ObservatoryText.number(
            row.time, .init(size: tokens.labelSize, color: theme.text.secondary), theme: theme)
        let top = NSStackView(views: [program, spacer(), time])
        let names = ObservatoryText.number(
            row.names, .init(size: tokens.whenSize, color: theme.text.primary), theme: theme)
        names.setAccessibilityIdentifier("smalti.vault.audit.names")
        let tags = NSStackView(views: row.tags.map { tag($0, theme: theme) })
        tags.spacing = tokens.tagGap
        let stack = NSStackView(views: [top, names, tags])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = tokens.auditGap
        stack.edgeInsets = NSEdgeInsets(
            top: tokens.auditPaddingVertical, left: tokens.rowLeading, bottom: tokens.auditPaddingVertical,
            right: theme.timeline.padding)
        top.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -(tokens.rowLeading + theme.timeline.padding))
            .isActive = true
        let cell = SelectableRow(content: stack, isSelected: isSelected, theme: theme, inset: false)
        cell.setAccessibilityIdentifier("smalti.vault.audit.row")
        return cell
    }

    private static func tag(_ tag: VaultAuditTag, theme: Theme) -> NSView {
        let tokens = theme.vault
        let label = ObservatoryText.label(
            tag.text, .init(size: tokens.labelSize, color: theme.text.primary), theme: theme)
        var views: [NSView] = [label]
        if tag.isError { views.insert(StatusDot(diameter: tokens.warningDot, color: tokens.error), at: 0) }
        let stack = NSStackView(views: views)
        stack.spacing = tokens.warningGap
        stack.edgeInsets = NSEdgeInsets(top: 0, left: tokens.tagPadding, bottom: 0, right: tokens.tagPadding)
        stack.wantsLayer = true
        stack.layer?.cornerRadius = tokens.tagRadius
        stack.layer?.backgroundColor = tokens.tagBackground.nsColor.cgColor
        stack.heightAnchor.constraint(equalToConstant: tokens.tagHeight).isActive = true
        return stack
    }

    private static func column(_ views: [NSView], theme: Theme) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = theme.vault.projectGap
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    static func spacer() -> NSView {
        let view = NSView()
        view.setContentHuggingPriority(.init(1), for: .horizontal)
        return view
    }
}

/// A row with the panel's selection: the accent's glow and a 2 pt edge on the left.
@MainActor
final class SelectableRow: NSView {
    init(content: NSView, isSelected: Bool, theme: Theme, inset: Bool = true) {
        super.init(frame: .zero)
        let tokens = theme.vault
        wantsLayer = true
        if isSelected { layer?.backgroundColor = tokens.selection.nsColor.cgColor }
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        let vertical = inset ? tokens.rowPaddingVertical : 0
        let leading = inset ? tokens.rowLeading : 0
        let trailing = inset ? theme.timeline.padding : 0
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: vertical),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vertical),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leading),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -trailing),
        ])
        if isSelected {
            let edge = ProcessesView.hairline(theme.accent)
            edge.translatesAutoresizingMaskIntoConstraints = false
            addSubview(edge)
            NSLayoutConstraint.activate([
                edge.leadingAnchor.constraint(equalTo: leadingAnchor), edge.topAnchor.constraint(equalTo: topAnchor),
                edge.bottomAnchor.constraint(equalTo: bottomAnchor),
                edge.widthAnchor.constraint(equalToConstant: theme.timeline.selectionEdgeWidth),
            ])
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.row)
        setAccessibilitySelected(isSelected)
    }

    @available(*, unavailable, message: "Built in code only")
    required init?(coder: NSCoder) { nil }
}
