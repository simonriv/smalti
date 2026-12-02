import AppKit
import SmaltiCore

/// Primary adapter for ⇧⌘B (spec F11 «Panel del baúl»): the focused pane's project in the vault, beside the panes.
/// It turns keys into `ManageSecrets` and `RecoveryCopy` calls and paints `VaultPanel`'s screens; the rules (what is
/// shown, what Touch ID asks, what the audit keeps) are the domain's. A revealed value lives here for 10 s and is
/// dropped with the panel; a copied one leaves the clipboard after 30 s unless something else replaced it.
@MainActor
final class VaultPanelController {
    struct Target: Equatable {
        let project: ProjectKey
        let displayPath: String
        /// The checkout the pane is in, whose `.env*` files the empty view offers to migrate.
        let checkout: String
    }

    struct Dependencies {
        let manage: ManageSecrets
        let session: VaultSession
        let recovery: RecoveryCopy
        let audit: any VaultAudit
        /// The vault's projects whose folder is gone, with their secret counts (read with the vault open).
        let missing: () -> [MissingVaultProject]
        let recoveryFiles: VaultRecoveryFiles
        let migrate: MigrateEnvFile
        /// `[vault] unlock_minutes`, for the locked view's text.
        let unlockMinutes: () -> Int
    }

    struct Actions {
        let target: () -> Target?
        let didClose: () -> Void
        let area: () -> NSView?
        let toggleKeys: () -> String
        /// ↵ on a file of the empty view: the migration card.
        let migrate: (String) -> Void
    }

    private enum Tab { case secrets, audit }

    /// What the in-place field is typing.
    private enum Editing: Equatable {
        case value(SecretReference)
        case name(environment: String)
        case exportPassphrase
        case importPassphrase(URL)
    }

    private let window: NSWindow
    private let dependencies: Dependencies
    private let actions: Actions
    private var view: VaultPanelView?
    private var trailing: NSLayoutConstraint?
    private var theme = Theme.obsidian
    private var tab = Tab.secrets
    private var target: Target?
    private var secrets: [SecretSummary] = []
    private var missing: [MissingVaultProject] = []
    private var files: [MigratableEnvFile] = []
    private var revealed: RevealedSecret?
    private var editing: Editing?
    private var pendingDelete: (reference: SecretReference, until: Date)?
    private var selection = 0
    private var screen: VaultPanelScreen?
    private var tick: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var texts: VaultPanelTexts { .current }

    init(window: NSWindow, dependencies: Dependencies, actions: Actions) {
        self.window = window
        self.dependencies = dependencies
        self.actions = actions
    }

    var isOpen: Bool { view != nil }
    /// The panel has the keyboard (opened or used); a click on a pane gives it back to the panes, as the timeline.
    private(set) var hasKeyboard = false

    func takeKeyboard() {
        guard let view else { return }
        hasKeyboard = true
        // The in-place field keeps it while typing.
        if let responder = window.firstResponder as? NSView, responder.isDescendant(of: view) { return }
        window.makeFirstResponder(view)
    }

    func releaseKeyboard() {
        hasKeyboard = false
    }

    /// The panel or its field is the first responder: ⌘C and the text keys are the panel's.
    var ownsFirstResponder: Bool {
        guard let view, let responder = window.firstResponder as? NSView else { return false }
        return responder.isDescendant(of: view)
    }

    // MARK: - Opening and closing

    func toggle(theme: Theme) {
        isOpen ? close() : open(theme: theme)
    }

    func open(theme: Theme) {
        guard !isOpen, let content = window.contentView, let area = actions.area() else { return }
        self.theme = theme
        let view = VaultPanelView(theme: theme, toggleKeys: actions.toggleKeys())
        view.onKey = { [weak self] key in self?.handle(key) }
        view.onSubmit = { [weak self] text in self?.submit(text) }
        view.onCancelField = { [weak self] in self?.cancelField() }
        view.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(view)
        let tokens = theme.timeline
        let trailing = view.trailingAnchor.constraint(equalTo: area.trailingAnchor, constant: -tokens.margin)
        NSLayoutConstraint.activate([
            trailing, view.widthAnchor.constraint(equalToConstant: tokens.width),
            view.topAnchor.constraint(equalTo: area.topAnchor, constant: tokens.margin),
            view.bottomAnchor.constraint(equalTo: area.bottomAnchor, constant: -tokens.margin),
        ])
        self.view = view
        self.trailing = trailing
        TimelineMotion.fadeIn(view, trailing: trailing, theme: theme)
        tab = .secrets
        selection = 0
        takeKeyboard()
        reload()
    }

    /// Closes without moving the focus; nothing revealed stays.
    func dismiss() {
        guard let view else { return }
        self.view = nil
        hasKeyboard = false
        tick?.cancel()
        noticeTask?.cancel()
        revealed = nil
        editing = nil
        pendingDelete = nil
        secrets = []
        missing = []
        files = []
        screen = nil
        if let trailing { TimelineMotion.fadeOut(view, trailing: trailing, theme: theme) }
        trailing = nil
    }

    private func close() {
        dismiss()
        actions.didClose()
    }

    /// The vault closed (⌘K, lock, sleep, deadline): the panel shows the locked view.
    func vaultClosed() {
        revealed = nil
        secrets = []
        paint()
    }

    // MARK: - ⌘K

    func exportRecovery(theme: Theme) {
        if !isOpen { open(theme: theme) }
        editing = .exportPassphrase
        paint()
    }

    func importRecovery(theme: Theme) {
        dependencies.recoveryFiles.chooseFile(in: window) { [weak self] file in
            guard let self else { return }
            if !isOpen { open(theme: theme) }
            editing = .importPassphrase(file)
            paint()
        }
    }

    func reassign(_ old: ProjectKey, theme: Theme) {
        guard let target = actions.target() else { return }
        if !isOpen { open(theme: theme) }
        let path = missing.first { $0.key == old }?.path ?? old.path
        perform { [self] () async throws(VaultError) -> String in
            try await dependencies.manage.reassign(old, to: target.project, reason: texts.vault.reasonPanel)
            return texts.notices.reassigned(["path": path, "name": ProjectNames.name(of: target.project.path)])
        }
    }

    // MARK: - Reading

    /// A migration finished: the open panel shows the new secrets and the file's new state.
    func refresh() {
        if isOpen { reload() }
    }

    private func reload() {
        target = actions.target()
        guard let target else { return }
        files = dependencies.migrate.files(in: target.checkout)
        guard dependencies.session.isOpen else {
            secrets = []
            return paint()
        }
        Task {
            do throws(VaultError) {
                secrets = try await dependencies.manage.list(target.project, reason: texts.vault.reasonPanel)
                missing = dependencies.missing()
            } catch {
                show(texts.message(for: error), isFailure: true)
            }
            paint()
        }
    }

    private func input(now: Date) -> VaultPanelInput? {
        guard let target else { return nil }
        var input = VaultPanelInput(
            project: target.project, displayPath: target.displayPath, isOpen: dependencies.session.isOpen,
            expiresAt: dependencies.session.expiresAt, secrets: secrets, now: now)
        input.missing = missing
        input.revealed = revealed
        input.files = files
        input.unlockMinutes = dependencies.unlockMinutes()
        return input
    }

    private func paint() {
        guard let view, let input = input(now: Date()) else { return }
        let screen =
            tab == .audit
            ? VaultPanel.audit(
                dependencies.audit.entries(for: input.project), input: input, texts: texts, timeZone: .current)
            : VaultPanel.screen(input, texts: texts)
        self.screen = screen
        let rows = selectableRows(screen)
        selection = min(selection, max(rows.count - 1, 0))
        view.show(screen, isAudit: tab == .audit, selected: rows.isEmpty ? nil : rows[selection], field: field())
    }

    /// The body indexes the arrows move between.
    private func selectableRows(_ screen: VaultPanelScreen) -> [Int] {
        switch screen.body {
        case .rows(let rows): rows.indices.filter { rows[$0].isSelectable }
        case .audit(let rows): Array(rows.indices)
        case .empty(_, _, let files, let add): (files + [add]).indices.filter { (files + [add])[$0].isSelectable }
        case .locked: []
        }
    }

    private var chosen: VaultPanelRow? {
        guard let screen else { return nil }
        switch screen.body {
        case .rows(let rows):
            let indexes = selectableRows(screen)
            return indexes.indices.contains(selection) ? rows[indexes[selection]] : nil
        case .empty(_, _, let files, let add):
            let indexes = selectableRows(screen)
            return indexes.indices.contains(selection) ? (files + [add])[indexes[selection]] : nil
        case .audit, .locked: return nil
        }
    }

    private func field() -> VaultPanelView.Field? {
        switch editing {
        case .value(let reference):
            VaultPanelView.Field(prompt: texts.notices.newValue(["name": reference.name.raw]), isSecure: true)
        case .name(let environment):
            VaultPanelView.Field(prompt: texts.notices.newName(["env": environment]), isSecure: false)
        case .exportPassphrase: VaultPanelView.Field(prompt: texts.notices.exportPrompt, isSecure: true)
        case .importPassphrase: VaultPanelView.Field(prompt: texts.notices.importPrompt, isSecure: true)
        case nil: nil
        }
    }

    // MARK: - Keys

    private func handle(_ key: VaultPanelView.Key) {
        switch key {
        case .up, .down: move(key == .up ? -1 : 1)
        case .open: openChosen()
        case .space: reveal()
        case .copy: copy()
        case .delete: delete()
        case .tab:
            tab = tab == .secrets ? .audit : .secrets
            selection = 0
            paint()
        case .close: close()
        }
    }

    private func move(_ step: Int) {
        guard let screen else { return }
        let count = selectableRows(screen).count
        guard count > 0 else { return }
        selection = min(max(selection + step, 0), count - 1)
        pendingDelete = nil
        paint()
    }

    private func openChosen() {
        guard tab == .secrets else { return }
        guard dependencies.session.isOpen else { return unlock() }
        switch chosen {
        case .secret(let row): editing = .value(row.reference)
        case .add(let environment, _): editing = .name(environment: environment)
        case .migrate(let path, _, _): return actions.migrate(path)
        default: return
        }
        paint()
    }

    private func unlock() {
        Task {
            do throws(VaultError) {
                _ = try await dependencies.session.read(reason: texts.vault.reasonPanel)
                reload()
            } catch {
                show(texts.message(for: error), isFailure: true)
            }
        }
    }

    private func cancelField() {
        editing = nil
        paint()
        if let view { window.makeFirstResponder(view) }
    }

    private func submit(_ text: String) {
        guard let editing, let target else { return }
        switch editing {
        case .name(let environment):
            guard let name = SecretName(text), let env = VaultEnvironment(environment) else {
                return show(texts.notices.invalidName(["name": text]), isFailure: true)
            }
            self.editing = .value(SecretReference(environment: env, name: name))
            paint()
        case .value(let reference):
            self.editing = nil
            perform { [self] () async throws(VaultError) -> String in
                try await dependencies.manage.set(
                    text, for: reference, in: target.project, reason: texts.vault.reasonPanel)
                return texts.notices.saved(["name": reference.name.raw])
            }
        case .exportPassphrase:
            exportCopy(passphrase: text)
        case .importPassphrase(let file):
            self.editing = nil
            perform { [self] () async throws(VaultError) -> String in
                let bytes = try dependencies.recoveryFiles.read(file)
                let count = try await dependencies.recovery.restore(
                    bytes, passphrase: text, reason: texts.vault.reasonImport)
                return texts.notices.imported(count)
            }
        }
    }

    private func exportCopy(passphrase: String) {
        Task {
            do throws(VaultError) {
                let bytes = try await dependencies.recovery.export(
                    passphrase: passphrase, reason: texts.vault.reasonExport)
                editing = nil
                paint()
                dependencies.recoveryFiles.save(bytes, from: window) { [weak self] outcome in
                    guard let self else { return }
                    switch outcome {
                    case .success(let path): show(texts.notices.exported(["path": path]), isFailure: false)
                    case .failure(let error): show(texts.message(for: error), isFailure: true)
                    }
                }
            } catch {
                show(texts.message(for: error), isFailure: true)
            }
        }
    }

    /// Runs a change, then reloads and says how it went.
    private func perform(_ change: @escaping () async throws(VaultError) -> String) {
        Task {
            do throws(VaultError) {
                let done = try await change()
                editing = nil
                reload()
                show(done, isFailure: false)
            } catch {
                paint()
                show(texts.message(for: error), isFailure: true)
            }
            if let view { window.makeFirstResponder(view) }
        }
    }

    // MARK: - Reveal, copy, delete

    private func reveal() {
        guard tab == .secrets, case .secret(let row) = chosen, let target else { return }
        if revealed?.reference == row.reference {
            revealed = nil
            return paint()
        }
        Task {
            do throws(VaultError) {
                let value = try await dependencies.manage.reveal(
                    row.reference, in: target.project,
                    reason: texts.vault.reasonReveal(["name": row.reference.name.raw]))
                let seconds = Double(theme.vault.revealSeconds)
                revealed = RevealedSecret(
                    secret: VaultSecretID(target.project, row.reference), value: value, until: Date() + seconds)
                countDown()
            } catch {
                show(texts.message(for: error), isFailure: true)
            }
        }
    }

    /// Repaints each second while a value is shown and drops it when its time runs out.
    private func countDown() {
        tick?.cancel()
        paint()
        tick = Task { [weak self] in
            while let self, let revealed = self.revealed {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                if revealed.until <= Date() { self.revealed = nil }
                self.paint()
            }
        }
    }

    private func copy() {
        if tab == .audit { return copyAuditRow() }
        guard case .secret(let row) = chosen, let target else { return }
        Task {
            do throws(VaultError) {
                let value = try await dependencies.manage.reveal(
                    row.reference, in: target.project,
                    reason: texts.vault.reasonReveal(["name": row.reference.name.raw]))
                let seconds = theme.vault.clipboardSeconds
                Clipboard.copyForAWhile(value, seconds: seconds)
                show(texts.copied(["seconds": String(seconds)]), isFailure: false)
            } catch {
                show(texts.message(for: error), isFailure: true)
            }
        }
    }

    private func copyAuditRow() {
        guard let screen, case .audit(let rows) = screen.body, rows.indices.contains(selection) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(rows[selection].copyText, forType: .string)
    }

    /// ⌘⌫ asks; a second ⌘⌫ on the same secret within a few seconds deletes it.
    private func delete() {
        guard tab == .secrets, case .secret(let row) = chosen, let target else { return }
        let now = Date()
        guard let pending = pendingDelete, pending.reference == row.reference, pending.until > now else {
            pendingDelete = (row.reference, now + Double(theme.vault.deleteConfirmSeconds))
            return show(texts.confirmDelete(["name": row.reference.name.raw]), isFailure: false)
        }
        pendingDelete = nil
        if revealed?.reference == row.reference { revealed = nil }
        perform { [self] () async throws(VaultError) -> String in
            try await dependencies.manage.delete(row.reference, in: target.project, reason: texts.vault.reasonPanel)
            return texts.notices.deleted(["name": row.reference.name.raw])
        }
    }

    private func show(_ text: String, isFailure: Bool) {
        view?.showNotice(text, isFailure: isFailure)
        noticeTask?.cancel()
        let seconds = theme.timeline.noticeSeconds
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.view?.showNotice(nil, isFailure: false) }
        }
    }
}

/// The clipboard holds a copied value only for a while: after `seconds` it is cleared, unless something else was
/// copied in between (its change count moved). Review 2 (I5): it stays on this Mac (no Universal Clipboard), is
/// marked concealed and transient so clipboard managers skip it (nspasteboard.org), and is cleared on quit too.
@MainActor
enum Clipboard {
    private static let markers = [
        NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),  // strings-catalog: keep
        NSPasteboard.PasteboardType("org.nspasteboard.TransientType"),  // strings-catalog: keep
    ]
    /// The change count of the value still waiting to be cleared.
    private static var pending: Int?

    static func copyForAWhile(_ text: String, seconds: Int) {
        let board = NSPasteboard.general
        // No `declareTypes`: it would clear again and drop `.currentHostOnly` (final review).
        board.prepareForNewContents(with: .currentHostOnly)
        board.setString(text, forType: .string)
        for marker in markers { board.setData(Data(), forType: marker) }
        let written = board.changeCount
        pending = written
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            clear(ifStill: written)
        }
    }

    /// The app is quitting: a value still on the clipboard leaves with it.
    static func clearOnQuit() {
        if let pending { clear(ifStill: pending) }
    }

    private static func clear(ifStill written: Int) {
        let board = NSPasteboard.general
        if board.changeCount == written { board.clearContents() }
        if pending == written { pending = nil }
    }
}
