import Foundation
import SmaltiCore

/// The vault's audit (spec F11, C10): one JSON line per entry in `<state>/vault/audit.jsonl`, `0600`. Each append
/// keeps the last `limit` entries of the last 90 days. A line that does not decode is skipped. Never a value: the
/// entries carry names and redacted arguments only.
@MainActor
public final class FileVaultAudit: VaultAudit {
    public static let standardLimit = 10_000
    static let maximumAge: TimeInterval = 90 * 86_400

    private let file: URL
    private let now: () -> Date
    private let limit: Int

    public init(file: URL, now: @escaping () -> Date, limit: Int = standardLimit) {
        self.file = file
        self.now = now
        self.limit = limit
    }

    public func append(_ entry: VaultAuditEntry) throws(VaultError) {
        let oldest = now().addingTimeInterval(-Self.maximumAge)
        let kept = (all() + [entry]).filter { $0.date >= oldest }.suffix(limit)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var data = Data()
        for item in kept {
            guard let line = try? encoder.encode(item) else { continue }
            data.append(line)
            data.append(0x0A)
        }
        do {
            let folder = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try AtomicFile.write(data, to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            throw .unreadable(operation: "write vault audit", cause: String(describing: error))
        }
    }

    public func entries(for project: ProjectKey) -> [VaultAuditEntry] {
        all().filter { $0.project == project }
    }

    private func all() -> [VaultAuditEntry] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(VaultAuditEntry.self, from: Data($0)) }
    }
}
