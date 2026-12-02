import Foundation
import SmaltiCore
import Testing

@testable import FileSessionAdapter

/// Spec F11 (C10): the vault's audit log on disk.
@MainActor
@Suite("Vault audit file")
struct FileVaultAuditTests {
    private let file = FileManager.default.temporaryDirectory
        .appending(path: "smalti-audit-\(UUID().uuidString)/vault/audit.jsonl")
    private let app = ProjectKey(path: "/r/app")

    private func entry(_ project: ProjectKey, at seconds: TimeInterval, program: String = "npm") -> VaultAuditEntry {
        VaultAuditEntry(
            id: UUID(), date: Date(timeIntervalSince1970: seconds), project: project,
            references: ["smalti://default/A"], pane: nil, program: program, arguments: "test", hasAgent: false,
            outcome: .granted, end: VaultRunEnd(exitStatus: 0, signal: nil, replacements: 1))
    }

    @Test func appendsAndReadsByProject() throws {
        let audit = FileVaultAudit(file: file, now: { Date(timeIntervalSince1970: 100) })
        let first = entry(app, at: 10)
        try audit.append(first)
        try audit.append(entry(ProjectKey(path: "/other"), at: 11))

        #expect(audit.entries(for: app) == [first])
    }

    @Test func keepsTheLastTenThousand() throws {
        let audit = FileVaultAudit(file: file, now: { Date(timeIntervalSince1970: 20_000) }, limit: 3)
        for second in 1...5 { try audit.append(entry(app, at: TimeInterval(10_000 + second))) }

        #expect(audit.entries(for: app).map(\.date.timeIntervalSince1970) == [10_003, 10_004, 10_005])
    }

    @Test func defaultLimitIsTheSpecs() {
        #expect(FileVaultAudit.standardLimit == 10_000)
    }

    @Test func dropsEntriesOlderThanNinetyDays() throws {
        let day: TimeInterval = 86_400
        let audit = FileVaultAudit(file: file, now: { Date(timeIntervalSince1970: 100 * day) })
        try audit.append(entry(app, at: 9 * day))
        try audit.append(entry(app, at: 11 * day))

        #expect(audit.entries(for: app).map(\.date.timeIntervalSince1970) == [11 * day])
    }

    @Test func skipsACorruptLine() throws {
        let audit = FileVaultAudit(file: file, now: { Date(timeIntervalSince1970: 100) })
        try audit.append(entry(app, at: 10))
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{not json\n".utf8))
        try handle.close()

        #expect(audit.entries(for: app).count == 1)
    }

    @Test func fileIsPrivate() throws {
        try FileVaultAudit(file: file, now: { Date(timeIntervalSince1970: 100) }).append(entry(app, at: 10))

        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func emptyWithoutAFile() {
        #expect(FileVaultAudit(file: file, now: { Date() }).entries(for: app).isEmpty)
    }
}
