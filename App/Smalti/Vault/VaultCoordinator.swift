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
    private var grants: [UUID: (grant: VaultGrant, pane: PaneID?)] = [:]
    private var waiting: [UUID: PaneID] = [:]
    /// The masker for what Smalti keeps or shows (scrollback, timeline, Observatory, logs); empty until the vault
    /// opens in this run of the app, then kept until the app quits (spec F11).
    private(set) var masker = SecretMasker.empty
    /// The panes with a run that holds (or is asking for) secrets.
    var onRunsChanged: (Set<PaneID>) -> Void = { _ in }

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
        masker = SecretMasker(secrets: vault.maskable, fingerprints: fingerprints)
    }

    func handle(_ call: VaultCall) {
        let request = request(for: call.info)
        if let pane = call.info.pane { waiting[call.id] = pane }
        runsChanged()
        let reason = VaultTexts.current.reasonRun(
            request.references.count,
            ["project": URL(filePath: request.project.path).lastPathComponent, "pane": paneLabel(call.info.pane)])
        Task {
            let outcome = await resolve.resolve(request, reason: reason)
            switch outcome {
            case .success(let grant):
                grants[call.id] = (grant, call.info.pane)
                call.reply(.success(grant.values))
            case .failure(let error):
                waiting[call.id] = nil
                runsChanged()
                call.reply(.failure(error))
            }
        }
    }

    /// The CLI's connection closed: its run ended (with how), or it vanished (nil).
    func ended(_ end: VaultCallEnd) {
        waiting[end.id] = nil
        if let (grant, _) = grants.removeValue(forKey: end.id) {
            resolve.finish(grant, end: end.end ?? VaultRunEnd(exitStatus: nil, signal: nil, replacements: 0))
        }
        runsChanged()
    }

    /// A caller that is not the bundled `smalti`: denied before the vault is asked, and audited.
    func refused(_ info: VaultCallInfo) {
        resolve.refuse(request(for: info), because: .untrustedCaller)
    }

    func screenLocked(_ isLocked: Bool) { session.screenLocked(isLocked) }

    func close() { session.close() }

    private func request(for info: VaultCallInfo) -> VaultRequest {
        VaultRequest(
            pane: info.pane, project: projectOf(info.directory), references: info.references, program: info.program,
            arguments: info.arguments, hasAgent: info.pane.flatMap(paneOf)?.hasAgent ?? false)
    }

    private func paneLabel(_ pane: PaneID?) -> String {
        pane.flatMap(paneOf)?.label ?? "smalti run"  // strings-catalog: keep
    }

    private func runsChanged() {
        onRunsChanged(Set(waiting.values))
    }
}

extension VaultTexts: Bilingual {}
