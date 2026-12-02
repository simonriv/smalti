import AppKit
import SmaltiCore

/// Primary adapter for ⌘K «Migrar <archivo> al baúl» (spec F11 «Migrar un .env»): reads the file's names through
/// `MigrateEnvFile.preview`, shows `MigrationCard` at the bottom of the focused pane and runs the migration with one
/// Touch ID. Space leaves a variable in the file, ⇥ asks for another environment, esc migrates nothing.
@MainActor
final class MigrationController {
    struct Dependencies {
        let migrate: MigrateEnvFile
        /// True the first time a migration finishes on this Mac: the done line adds the recovery copy's reminder.
        let isFirstMigration: () -> Bool
    }

    struct Actions {
        let target: () -> VaultPanelController.Target?
        /// The focused pane's container: the card sits at its bottom, over a scrim.
        let container: () -> NSView?
        let report: (_ text: String) -> Void
        let didFinish: () -> Void
    }

    private let window: NSWindow
    private let dependencies: Dependencies
    private let actions: Actions
    private var view: MigrationView?
    private var scrim: NSView?
    private var theme = Theme.obsidian
    private var preview: MigrationPreview?
    private var target: VaultPanelController.Target?
    private var state = MigrationCardState()
    private var isTypingEnvironment = false
    private var isRunning = false
    private var texts: VaultPanelTexts { .current }

    init(window: NSWindow, dependencies: Dependencies, actions: Actions) {
        self.window = window
        self.dependencies = dependencies
        self.actions = actions
    }

    var isOpen: Bool { view != nil }

    var ownsFirstResponder: Bool {
        guard let view, let responder = window.firstResponder as? NSView else { return false }
        return responder.isDescendant(of: view)
    }

    func takeKeyboard() {
        guard let view, !ownsFirstResponder else { return }
        window.makeFirstResponder(view)
    }

    /// Reads the file and shows its card; a file that cannot be migrated says why in the status bar.
    func start(_ path: String, theme: Theme) {
        // Review 2 (M8): a migration in flight finishes first; its end would close a second card.
        guard !isRunning else { return }
        dismiss()
        guard let target = actions.target() else { return }
        self.theme = theme
        Task {
            do throws(VaultError) {
                let preview = try await dependencies.migrate.preview(file: path, project: target.project)
                self.target = target
                self.preview = preview
                state = MigrationCardState()
                show()
            } catch {
                actions.report(texts.message(for: error))
            }
        }
    }

    func dismiss() {
        view?.removeFromSuperview()
        scrim?.removeFromSuperview()
        view = nil
        scrim = nil
        preview = nil
        isTypingEnvironment = false
    }

    private func show() {
        guard view == nil, let content = window.contentView, let container = actions.container() else { return }
        let tokens = theme.vault.migration
        let scrim = NSView()
        scrim.wantsLayer = true
        scrim.layer?.backgroundColor = tokens.scrim.nsColor.cgColor
        scrim.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scrim)
        let card = MigrationView(theme: theme)
        card.onKey = { [weak self] key in self?.handle(key) }
        card.onSubmit = { [weak self] text in self?.submit(text) }
        card.onCancelField = { [weak self] in self?.cancelField() }
        card.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(card)
        let margin = theme.approvalCard.margin
        let width = card.widthAnchor.constraint(equalToConstant: tokens.width)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scrim.topAnchor.constraint(equalTo: container.topAnchor),
            scrim.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            scrim.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrim.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            card.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            card.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -margin),
            card.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, constant: -2 * margin), width,
            card.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor, constant: margin),
        ])
        self.view = card
        self.scrim = scrim
        paint()
        window.makeFirstResponder(card)
    }

    private func paint() {
        guard let view, let preview, let target else { return }
        let card = MigrationCard.make(
            preview, state: state, context: .init(displayPath: target.displayPath, texts: texts))
        let field =
            isTypingEnvironment
            ? VaultPanelView.Field(prompt: texts.notices.newEnvironment, isSecure: false) : nil
        view.show(card, selected: state.selection, field: field)
    }

    private func handle(_ key: VaultPanelView.Key) {
        guard let preview, !isRunning else { return }
        switch key {
        case .up, .down:
            let step = key == .up ? -1 : 1
            state.selection = min(max(state.selection + step, 0), max(preview.names.count - 1, 0))
        case .space:
            guard preview.names.indices.contains(state.selection) else { return }
            let name = preview.names[state.selection]
            if state.excluded.remove(name) == nil { state.excluded.insert(name) }
        case .tab: isTypingEnvironment = true
        case .open: return run()
        case .close: return close()
        case .copy, .delete: return
        }
        paint()
    }

    private func submit(_ text: String) {
        guard let environment = VaultEnvironment(text.trimmingCharacters(in: .whitespaces)) else {
            return actions.report(texts.notices.invalidName(["name": text]))
        }
        state.environment = environment
        cancelField()
    }

    private func cancelField() {
        isTypingEnvironment = false
        paint()
        if let view { window.makeFirstResponder(view) }
    }

    private func close() {
        dismiss()
        actions.didFinish()
    }

    private func run() {
        guard let preview else { return }
        let fileName = URL(filePath: preview.path).lastPathComponent
        let count = preview.names.count - state.excluded.count
        let reason = texts.vault.reasonMigrate(count, ["file": fileName])
        let (excluded, environment) = (state.excluded, state.environment)
        isRunning = true
        Task {
            defer { isRunning = false }
            do throws(VaultError) {
                let moved = try await dependencies.migrate.run(
                    preview, excluding: excluded, environment: environment, reason: reason)
                let line = MigrationCard.done(
                    moved, file: fileName, isFirst: dependencies.isFirstMigration(), texts: texts)
                close()
                actions.report(line)
            } catch {
                actions.report(texts.message(for: error))
            }
        }
    }
}
