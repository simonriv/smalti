import AppKit
import SmaltiCore

/// F11's panel (`docs/specs/F11-assets/mockup.html`): a 480 pt card on the right of the panes, like the timeline,
/// with the header and its two chips, the project line, the body (rows, audit, empty or locked) and the key footer.
/// One field appears in place when a value, a name or a passphrase is typed; it is the only way text gets in.
@MainActor
final class VaultPanelView: NSView, NSTextFieldDelegate {
    typealias Key = VaultPanelKey

    /// What the in-place field asks for.
    struct Field: Equatable {
        let prompt: String
        let isSecure: Bool
    }

    private let theme: Theme
    private let secretsChip: TimelineChip
    private let auditChip: TimelineChip
    private let name = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let body = NSStackView()
    private let scroll = NSScrollView()
    private let keys = NSStackView()
    private let notice = NSTextField(labelWithString: "")
    private var field: NSTextField?
    var onKey: ((Key) -> Void)?
    var onSubmit: ((String) -> Void)?
    var onCancelField: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    init(theme: Theme, toggleKeys: String) {
        self.theme = theme
        secretsChip = TimelineChip(
            String(localized: "Secrets"), keys: toggleKeys, theme: theme, identifier: "smalti.vault.chip.secrets")
        auditChip = TimelineChip(
            String(localized: "Audit"), keys: "⇥", theme: theme, identifier: "smalti.vault.chip.audit")
        super.init(frame: .zero)
        wantsLayer = true
        let timeline = theme.timeline
        layer?.cornerRadius = timeline.radius
        layer?.backgroundColor = theme.vault.surface.nsColor.cgColor
        layer?.borderColor = timeline.border.nsColor.cgColor
        layer?.borderWidth = theme.chrome.hairlineWidth
        shadow = NSShadow()
        layer?.shadowOpacity = Float(timeline.shadowOpacity)
        layer?.shadowRadius = timeline.shadowRadius
        layer?.shadowOffset = CGSize(width: timeline.shadowOffsetX, height: 0)
        layoutAll()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Secrets Vault"))
        setAccessibilityIdentifier("smalti.vault")
    }

    @available(*, unavailable, message: "Built in code only")
    required init?(coder: NSCoder) { nil }

    private func layoutAll() {
        let timeline = theme.timeline
        let views: [NSView] = [
            header(), ProcessesView.hairline(theme.strip.bottomBorder), project(),
            ProcessesView.hairline(theme.strip.bottomBorder), scroll, ProcessesView.hairline(theme.strip.bottomBorder),
            footer(),
        ]
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        for hairline in views where hairline is NSBox {
            hairline.heightAnchor.constraint(equalToConstant: theme.chrome.hairlineWidth).isActive = true
        }
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 0
        body.translatesAutoresizingMaskIntoConstraints = false
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(body)
        scroll.documentView = document
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.setContentHuggingPriority(.init(1), for: .vertical)
        scroll.setContentCompressionResistancePriority(.init(1), for: .vertical)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            views[0].heightAnchor.constraint(equalToConstant: timeline.headerHeight),
            views[6].heightAnchor.constraint(equalToConstant: timeline.footerHeight),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            body.topAnchor.constraint(equalTo: document.topAnchor, constant: timeline.listTop),
            body.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            body.bottomAnchor.constraint(equalTo: document.bottomAnchor),
        ])
    }

    private func header() -> NSView {
        let timeline = theme.timeline
        let title = ObservatoryText.label(
            String(localized: "Secrets Vault"),
            .init(size: theme.observatory.stripTitleSize, color: theme.text.title, weight: timeline.titleWeight),
            theme: theme)
        let stack = NSStackView(views: [
            title, VaultRowView.spacer(), secretsChip, auditChip, KbdView("esc", theme: theme),
        ])
        stack.spacing = timeline.headerGap
        stack.edgeInsets = NSEdgeInsets(top: 0, left: timeline.padding, bottom: 0, right: timeline.headerTrailing)
        return stack
    }

    private func project() -> NSView {
        let tokens = theme.vault
        name.font = theme.interfaceFont(size: tokens.projectNameSize, weight: theme.timeline.titleWeight)
        name.textColor = theme.text.title.nsColor
        status.font = theme.interfaceFont(size: tokens.pathSize)
        status.textColor = theme.text.primary.nsColor
        status.setAccessibilityIdentifier("smalti.vault.status")
        subtitle.font = theme.interfaceFont(size: tokens.pathSize)
        subtitle.textColor = theme.text.secondary.nsColor
        subtitle.lineBreakMode = .byTruncatingHead
        subtitle.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        subtitle.setAccessibilityIdentifier("smalti.vault.subtitle")
        let lock = NSImageView()
        lock.contentTintColor = theme.text.primary.nsColor
        lock.identifier = NSUserInterfaceItemIdentifier("lock")
        let top = NSStackView(views: [name, VaultRowView.spacer(), lock, status])
        top.spacing = theme.timeline.statusGap
        let stack = NSStackView(views: [top, subtitle])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = tokens.projectGap
        stack.edgeInsets = NSEdgeInsets(
            top: tokens.projectPaddingVertical, left: theme.timeline.padding, bottom: tokens.projectPaddingVertical,
            right: theme.timeline.padding)
        top.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * theme.timeline.padding).isActive = true
        return stack
    }

    private func footer() -> NSView {
        let timeline = theme.timeline
        keys.spacing = timeline.footerGap
        keys.setClippingResistancePriority(.defaultLow, for: .horizontal)
        notice.font = theme.interfaceFont(size: timeline.smallFontSize)
        notice.textColor = theme.text.primary.nsColor
        notice.lineBreakMode = .byTruncatingHead
        notice.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        notice.setAccessibilityIdentifier("smalti.vault.notice")
        let stack = NSStackView(views: [keys, VaultRowView.spacer(), notice])
        stack.edgeInsets = NSEdgeInsets(top: 0, left: timeline.padding, bottom: 0, right: timeline.padding)
        return stack
    }

    // MARK: - Showing

    /// Paints the screen; `selected` is the index of the chosen row in the body, `field` replaces that row's value.
    func show(_ screen: VaultPanelScreen, isAudit: Bool, selected: Int?, field: Field?) {
        secretsChip.isOn = !isAudit
        auditChip.isOn = isAudit
        name.stringValue = screen.name
        status.stringValue = screen.status
        subtitle.stringValue = screen.subtitle
        if let lock = status.superview?.subviews.first(where: { $0.identifier?.rawValue == "lock" }) as? NSImageView {
            lock.image = NSImage(
                systemSymbolName: screen.isOpen ? "lock.open" : "lock", accessibilityDescription: nil)
        }
        showKeys(field == nil ? screen.keys : VaultPanelTexts.current.editKeys)
        body.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for view in views(for: screen.body, selected: selected) { add(view) }
        if let field { showField(field, after: selected) } else { self.field = nil }
    }

    private func views(for body: VaultPanelScreen.Body, selected: Int?) -> [NSView] {
        switch body {
        case .rows(let rows):
            rows.enumerated().map { VaultRowView.view(for: $1, isSelected: $0 == selected, theme: theme) }
        case .audit(let rows):
            rows.enumerated().map { VaultRowView.audit($1, isSelected: $0 == selected, theme: theme) }
        case .empty(let title, let text, let files, let add):
            [message(title, text, icon: nil)] + filesCaption(files)
                + (files + [add]).enumerated().map {
                    VaultRowView.view(for: $1, isSelected: $0 == selected, theme: theme)
                }
        case .locked(let title, let text):
            [message(title, text, icon: "lock")]
        }
    }

    /// «Archivos de acme» above the `.env*` files, when the checkout has any.
    private func filesCaption(_ files: [VaultPanelRow]) -> [NSView] {
        guard !files.isEmpty else { return [] }
        return [
            VaultRowView.view(
                for: .otherProjects(VaultPanelTexts.current.files.filesOf(["name": name.stringValue])),
                isSelected: false, theme: theme)
        ]
    }

    private func add(_ view: NSView) {
        body.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }

    private func message(_ title: String, _ text: String, icon: String?) -> NSView {
        let tokens = theme.vault
        let heading = NSTextField(wrappingLabelWithString: title)
        heading.font = theme.interfaceFont(size: theme.timeline.emptyTitleSize, weight: theme.timeline.titleWeight)
        heading.textColor = theme.text.title.nsColor
        heading.setAccessibilityIdentifier("smalti.vault.message.title")
        let paragraph = NSTextField(wrappingLabelWithString: text)
        paragraph.font = theme.interfaceFont(size: theme.timeline.emptyBodySize)
        paragraph.textColor = theme.text.primary.nsColor
        var views: [NSView] = [heading, paragraph]
        if let icon {
            let image = NSImageView(image: NSImage(systemSymbolName: icon, accessibilityDescription: nil) ?? NSImage())
            image.symbolConfiguration = .init(pointSize: tokens.lockIconSize, weight: .regular)
            image.contentTintColor = theme.text.secondary.nsColor
            views.insert(image, at: 0)
        }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = theme.timeline.emptyGap
        stack.edgeInsets = NSEdgeInsets(
            top: tokens.emptyPaddingVertical, left: tokens.emptyPaddingHorizontal, bottom: tokens.emptyPaddingVertical,
            right: tokens.emptyPaddingHorizontal)
        let width = theme.timeline.width - 2 * tokens.emptyPaddingHorizontal
        heading.preferredMaxLayoutWidth = width
        paragraph.preferredMaxLayoutWidth = width
        return stack
    }

    private func showKeys(_ hints: [VaultKeyHint]) {
        keys.views.forEach(keys.removeView)
        for hint in hints {
            let label = ObservatoryText.label(
                hint.label, .init(size: theme.timeline.smallFontSize, color: theme.text.secondary), theme: theme)
            // A label is never squeezed to its first letter: the bar clips at its end, as on the board.
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
            label.setContentHuggingPriority(.required, for: .horizontal)
            let pair = NSStackView(views: [KbdView(hint.key, theme: theme), label])
            pair.spacing = theme.timeline.footerKeyGap
            pair.setHuggingPriority(.required, for: .horizontal)
            keys.addView(pair, in: .leading)
        }
    }

    func showNotice(_ text: String?, isFailure: Bool) {
        notice.stringValue = text ?? ""
        notice.textColor = (isFailure ? theme.vault.error : theme.text.primary).nsColor
    }

    // MARK: - The in-place field

    private func showField(_ request: Field, after selected: Int?) {
        let tokens = theme.vault
        let input = request.isSecure ? NSSecureTextField() : NSTextField()
        input.font = theme.monospacedFont(size: tokens.valueSize)
        input.textColor = theme.text.title.nsColor
        input.placeholderString = request.prompt
        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.delegate = self
        input.setAccessibilityIdentifier("smalti.vault.field")
        let box = TimelineParts.searchBox(input, theme: theme)
        box.setAccessibilityIdentifier("smalti.vault.fieldBox")
        let row = NSStackView(views: [box])
        row.edgeInsets = NSEdgeInsets(
            top: tokens.rowPaddingVertical, left: theme.timeline.padding, bottom: tokens.rowPaddingVertical,
            right: theme.timeline.padding)
        let index = min((selected ?? body.arrangedSubviews.count - 1) + 1, body.arrangedSubviews.count)
        body.insertArrangedSubview(row, at: index)
        row.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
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

    // MARK: - Keys

    override func keyDown(with event: NSEvent) {
        guard let key = Self.key(for: event) else { return super.keyDown(with: event) }
        if key.accepts(isRepeat: event.isARepeat) { onKey?(key) }
    }

    /// ⌘C and ⌘⌫ while the panel has the keyboard: the terminal's ⌘C passes through while the panel is open.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command,
            let responder = window?.firstResponder as? NSView, responder === self
        else { return super.performKeyEquivalent(with: event) }
        if event.charactersIgnoringModifiers?.lowercased() == "c" {
            if !event.isARepeat { onKey?(.copy) }
            return true
        }
        if event.specialKey == .backspace || event.specialKey == .delete {
            // A held ⌘⌫ must not confirm its own delete (review 2, I4).
            if !event.isARepeat { onKey?(.delete) }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private static let escapeKeyCode: UInt16 = 53

    static func key(for event: NSEvent) -> Key? {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return nil }
        if event.keyCode == escapeKeyCode { return .close }
        switch event.specialKey {
        case .upArrow: return .up
        case .downArrow: return .down
        case .carriageReturn, .enter, .newline: return .open
        case .tab: return .tab
        default: break
        }
        return event.charactersIgnoringModifiers == " " ? .space : nil
    }
}

/// A document view that grows downwards, so the list starts at the top.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
