import Foundation

/// What `smalti run` asks: the variables whose value is a reference, in the project of its folder (the app fills
/// in the project and whether the pane has an agent).
public struct VaultRequest: Sendable {
    public let pane: PaneID?
    public let project: ProjectKey
    public let references: [String: SecretReference]
    public let program: String
    public let arguments: [String]
    public let hasAgent: Bool
    /// The pane as the panel names it ("api · 1"): the audit keeps it, an id would mean nothing after a restart.
    public var paneLabel: String?

    public init(
        pane: PaneID?, project: ProjectKey, references: [String: SecretReference], program: String,
        arguments: [String], hasAgent: Bool
    ) {
        self.pane = pane
        self.project = project
        self.references = references
        self.program = program
        self.arguments = arguments
        self.hasAgent = hasAgent
    }
}

/// The values handed to one `smalti run`, and the audit line its end completes.
public struct VaultGrant: Sendable {
    public let values: [String: [UInt8]]
    let entry: VaultAuditEntry
}

/// Answers `smalti run` (spec F11): every reference resolved or none, the use recorded, and an audit line for each
/// refusal and each finished run, without values.
@MainActor
public final class ResolveSecrets {
    private let session: VaultSession
    private let audit: any VaultAudit
    private let settings: () -> VaultSettings
    private let now: () -> Date

    public init(
        session: VaultSession, audit: any VaultAudit, settings: @escaping () -> VaultSettings,
        now: @escaping () -> Date
    ) {
        self.session = session
        self.audit = audit
        self.settings = settings
        self.now = now
    }

    public func resolve(_ request: VaultRequest, reason: String) async -> Result<VaultGrant, VaultError> {
        guard settings().isEnabled else { return refused(request, .disabled) }
        do {
            let values = try await session.update(reason: reason) { (vault) throws(VaultError) in
                try Self.values(for: request, in: &vault, at: now())
            }
            return .success(VaultGrant(values: values, entry: entry(for: request, outcome: .granted, values: values)))
        } catch {
            return refused(request, error)
        }
    }

    /// A refusal decided before the vault was asked (an untrusted caller).
    public func refuse(_ request: VaultRequest, because error: VaultError) {
        _ = refused(request, error)
    }

    public func finish(_ grant: VaultGrant, end: VaultRunEnd) {
        var entry = grant.entry
        entry.end = end
        try? audit.append(entry)
    }

    private func refused(_ request: VaultRequest, _ error: VaultError) -> Result<VaultGrant, VaultError> {
        try? audit.append(entry(for: request, outcome: .denied(Self.code(of: error)), values: [:]))
        return .failure(error)
    }

    private static func values(for request: VaultRequest, in vault: inout Vault, at date: Date) throws(VaultError)
        -> [String: [UInt8]]
    {
        let missing = Set(request.references.values.filter { vault.record($0, in: request.project) == nil })
        guard missing.isEmpty else { throw .missing(missing.sorted { $0.text < $1.text }) }
        vault.markUsed(request.references.values, in: request.project, at: date)
        return request.references.compactMapValues { vault.record($0, in: request.project)?.value }
    }

    private func entry(for request: VaultRequest, outcome: VaultAuditEntry.Outcome, values: [String: [UInt8]])
        -> VaultAuditEntry
    {
        var masker = OutputMasker(
            patterns: values.values.flatMap { value in
                SecretVariants.fragments(of: value).map { MaskPattern(bytes: $0, replacement: Array("•••".utf8)) }
            })
        let shown = masker.feed(Array(request.arguments.joined(separator: " ").utf8)) + masker.finish()
        return VaultAuditEntry(
            id: UUID(), date: now(), project: request.project,
            references: Set(request.references.values.map(\.text)).sorted(),
            pane: request.paneLabel ?? request.pane?.description,
            program: request.program, arguments: CommandRedaction.redacted(String(decoding: shown, as: UTF8.self)),
            hasAgent: request.hasAgent, outcome: outcome)
    }

    /// The stable code of an error, for the audit and the socket.
    public nonisolated static func code(of error: VaultError) -> String {
        switch error {
        case .cancelled: "cancelled"
        case .screenLocked: "screenLocked"
        case .disabled: "disabled"
        case .untrustedCaller: "untrustedCaller"
        case .missing: "missing"
        case .conflict: "conflict"
        case .unreadable: "unreadable"
        case .tampered: "tampered"
        case .wrongPassphrase: "wrongPassphrase"
        case .weakPassphrase: "weakPassphrase"
        case .valuesStillInFile: "valuesStillInFile"
        case .fileChanged: "fileChanged"
        case .alreadyInVault: "alreadyInVault"
        }
    }
}
