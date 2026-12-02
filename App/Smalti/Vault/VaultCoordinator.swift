import Foundation
import IPCAdapter
import SmaltiCore

/// F11: the app's side of `smalti run`. Each call from the bundled CLI becomes a `VaultRequest` (the project from
/// the folder, whether the pane has an agent), `ResolveSecrets` answers it with one Touch ID for the window, the pane
/// shows the lock until the CLI's connection ends, and the end completes the audit line. A primary adapter: it maps
/// and forwards, the rules live in `ResolveSecrets` and `VaultSession`.
@MainActor
final class VaultCoordinator {
    struct Pane {
        let label: String
        let hasAgent: Bool
    }

    let session: VaultSession
    private let resolve: ResolveSecrets
    private let projectOf: (String) -> ProjectKey
    private let paneOf: (PaneID) -> Pane?
    /// Review 2 (I1): a grant that arrives after its CLI left is audited at once and never kept.
    private var calls = VaultCalls<VaultGrant>()
    private var waiting: [UUID: PaneID] = [:]
    /// The masker for what Smalti keeps or shows (scrollback, timeline, Observatory, logs); empty until the vault
    /// opens in this run of the app, then kept until the app quits (spec F11).
    private(set) var masker = SecretMasker.empty
    /// The panes with a run that holds (or is asking for) secrets.
    var onRunsChanged: (Set<PaneID>) -> Void = { _ in }
    /// The vault closed from the app (⌘K, lock, sleep): open panels show the locked view.
    var onClosed: () -> Void = {}
    /// How many secrets each project has, as of the last read: ⌘K and the panel list the missing ones from it.
    private(set) var projectCounts: [ProjectKey: Int] = [:]
    /// Review 2 (I2): wakes at the deadline and closes the vault, so the data key leaves memory then. It exists only
    /// while the vault is open.
    private var expiry: Task<Void, Never>?

    init(
        session: VaultSession, resolve: ResolveSecrets, projectOf: @escaping (String) -> ProjectKey,
        paneOf: @escaping (PaneID) -> Pane?
    ) {
        self.session = session
        self.resolve = resolve
        self.projectOf = projectOf
        self.paneOf = paneOf
    }

    /// A new masker from every secret of the vault; the session calls it on each read.
    func vaultRead(_ vault: Vault, fingerprints: some SecretFingerprints) {
        // Review 2 (M7): the masker only grows while the app runs, so a rotated value stays masked.
        masker = masker.merging(SecretMasker(secrets: vault.maskable, fingerprints: fingerprints))
        projectCounts = vault.projects.mapValues { environments in environments.values.reduce(0) { $0 + $1.count } }
        closeWhenDue()
    }

    private func closeWhenDue() {
        expiry?.cancel()
        guard let deadline = session.expiresAt else { return }
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(deadline.timeIntervalSinceNow, 0)))
            guard !Task.isCancelled, let self else { return }
            // Still open (the time grew, the clock moved): wait for the new deadline (final review).
            if session.isOpen { closeWhenDue() } else { close() }
        }
    }

    /// The project a folder belongs to in the vault.
    func project(of directory: String) -> ProjectKey { projectOf(directory) }

    /// ⌘K's view of the vault for the focused pane's folder (spec F11: «Cerrar el baúl», «Reasignar a …»).
    func catalog(directory: String?, exists: (String) -> Bool, files: [MigratableEnvFile]) -> VaultCatalogState {
        VaultCatalogState(
            isOpen: session.isOpen, missing: projectCounts.keys.filter { !exists($0.path) }.sorted(),
            current: directory.map { ProjectNames.name(of: projectOf($0).path) }, files: files)
    }

    func handle(_ call: VaultCall) {
        let request = request(for: call.info)
        calls.asked(call.id)
        if let pane = call.info.pane { waiting[call.id] = pane }
        runsChanged()
        let reason = VaultTexts.current.reasonRun(
            request.references.count,
            ["project": URL(filePath: request.project.path).lastPathComponent, "pane": paneLabel(call.info.pane)])
        Task {
            let outcome = await resolve.resolve(request, reason: reason)
            switch outcome {
            case .success(let grant):
                switch calls.granted(grant, to: call.id) {
                case .keep: call.reply(.success(grant.values))
                case .finishNow: resolve.finish(grant, end: VaultRunEnd(exitStatus: nil, signal: nil, replacements: 0))
                }
            case .failure(let error):
                calls.refused(call.id)
                waiting[call.id] = nil
                runsChanged()
                call.reply(.failure(error))
            }
        }
    }

    /// The CLI's connection closed: its run ended (with how), or it vanished (nil).
    func ended(_ end: VaultCallEnd) {
        waiting[end.id] = nil
        if let grant = calls.ended(end.id) {
            resolve.finish(grant, end: end.end ?? VaultRunEnd(exitStatus: nil, signal: nil, replacements: 0))
        }
        runsChanged()
    }

    /// A caller that is not the bundled `smalti`: denied before the vault is asked, and audited.
    func refused(_ info: VaultCallInfo) {
        resolve.refuse(request(for: info), because: .untrustedCaller)
    }

    /// New `[vault]` settings: a shorter time can close the vault now, a longer one moves its deadline.
    func apply(_ settings: VaultSettings) {
        let wasOpen = session.isOpen
        session.update(settings)
        if session.isOpen { closeWhenDue() } else if wasOpen { close() }
    }

    func screenLocked(_ isLocked: Bool) {
        session.screenLocked(isLocked)
        guard isLocked else { return }
        expiry?.cancel()
        onClosed()
    }

    func close() {
        expiry?.cancel()
        expiry = nil
        session.close()
        onClosed()
    }

    private func request(for info: VaultCallInfo) -> VaultRequest {
        let pane = info.pane.flatMap(paneOf)
        var request = VaultRequest(
            pane: info.pane, project: projectOf(info.directory), references: info.references, program: info.program,
            arguments: info.arguments, hasAgent: pane?.hasAgent ?? false)
        request.paneLabel = pane?.label
        return request
    }

    private func paneLabel(_ pane: PaneID?) -> String {
        pane.flatMap(paneOf)?.label ?? "smalti run"  // strings-catalog: keep
    }

    private func runsChanged() {
        onRunsChanged(Set(waiting.values))
    }
}

extension VaultTexts: Bilingual {}
extension VaultPanelTexts: Bilingual {}
