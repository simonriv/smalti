import Foundation
import OSLog
import SmaltiCore

/// `DiagnosticLog` over the unified log: this process's entries of one subsystem, since the app started. What the
/// code logged as private stays redacted, and `info` and `debug` entries are not kept by the system, so notices,
/// errors and faults are what comes out. After the heading, one line per entry: `fecha · categoría · nivel · mensaje`,
/// with the date in local time, and the user's home folder written as ~ (the file goes into a public issue, and error
/// descriptions carry working directories). Not isolated to the main actor: reading and writing run on the caller's executor.
public final class OSLogDiagnostics: DiagnosticLog {
    private let subsystem: String
    /// F11: each line passes the vault's masker before it is written; identity without a vault.
    private let mask: @Sendable (String) -> String

    public init(subsystem: String, mask: @escaping @Sendable (String) -> String = { $0 }) {
        self.subsystem = subsystem
        self.mask = mask
    }

    public func export(to file: URL, heading: String) async throws(DiagnosticLogError) {
        let path = file.path(percentEncoded: false)
        let lines: [String]
        do {
            lines = try entries()
        } catch {
            throw .exportFailed(file: path, reason: "the unified log could not be read: \(error.localizedDescription)")
        }
        do {
            try ([heading] + lines).joined(separator: "\n").appending("\n").write(
                to: file, atomically: true, encoding: .utf8)
        } catch {
            throw .exportFailed(file: path, reason: error.localizedDescription)
        }
    }

    private func entries() throws -> [String] {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let predicate = NSPredicate(format: "subsystem == %@", subsystem)
        let home = NSHomeDirectory()
        return try store.getEntries(matching: predicate).compactMap { $0 as? OSLogEntryLog }.map {
            mask(Self.line($0)).replacingOccurrences(of: home, with: "~")
        }
    }

    private static func line(_ entry: OSLogEntryLog) -> String {
        let date = entry.date.formatted(Date.ISO8601FormatStyle(timeZone: .current))
        return [date, entry.category, level(entry.level), entry.composedMessage].joined(separator: " · ")
    }

    private static func level(_ level: OSLogEntryLog.Level) -> String {
        switch level {
        case .debug: "debug"
        case .info: "info"
        case .notice: "notice"
        case .error: "error"
        case .fault: "fault"
        default: "?"
        }
    }
}
