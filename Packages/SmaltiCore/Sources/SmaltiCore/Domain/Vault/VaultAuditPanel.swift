import Foundation

/// One launch in the audit tab: when, what ran, which names, and tags for the pane, who, the exit and the masking.
public struct VaultAuditRow: Equatable, Sendable {
    public let time: String
    public let program: String
    public let names: String
    public let tags: [VaultAuditTag]

    /// The row as one line of text, for ⌘C.
    public var copyText: String {
        [time, program, names, tags.map(\.text).joined(separator: " · ")].joined(separator: "  ")
    }
}

public struct VaultAuditTag: Equatable, Sendable {
    public let text: String
    /// Drawn with the error dot: a failed exit or a denial.
    public let isError: Bool

    public init(_ text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }
}

extension VaultPanel {
    /// The audit keeps 90 days (spec F11); the tab shows the same window.
    public static let auditDays = 90
    private static let secondsPerDay = 86_400.0
    private static let signalNames: [Int32: String] = [
        1: "SIGHUP", 2: "SIGINT", 3: "SIGQUIT", 6: "SIGABRT", 9: "SIGKILL", 13: "SIGPIPE", 15: "SIGTERM",
    ]

    public static func audit(
        _ entries: [VaultAuditEntry], input: VaultPanelInput, texts: VaultPanelTexts, timeZone: TimeZone
    ) -> VaultPanelScreen {
        let since = input.now.addingTimeInterval(-Double(auditDays) * secondsPerDay)
        let shown = entries.filter { $0.project == input.project && $0.date >= since }.sorted { $0.date > $1.date }
        let denied = shown.filter { $0.outcome != .granted }.count
        let figures = texts.audit.launches(shown.count) + " · " + texts.audit.denials(denied)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return VaultPanelScreen(
            name: ProjectNames.name(of: input.project.path),
            status: input.isOpen ? texts.open : texts.closed, isOpen: input.isOpen,
            subtitle: texts.scope(["path": input.displayPath]) + " · " + figures,
            body: .audit(shown.map { row($0, texts: texts.audit, calendar: calendar) }), keys: texts.auditKeys)
    }

    private static func row(_ entry: VaultAuditEntry, texts: VaultAuditTexts, calendar: Calendar) -> VaultAuditRow {
        let isGranted = entry.outcome == .granted
        let names = entry.references.map { String($0.dropFirst(SecretReference.scheme.count)) }
        return VaultAuditRow(
            time: clock(entry.date, calendar: calendar),
            program: entry.arguments.isEmpty ? entry.program : entry.program + " " + entry.arguments,
            names: isGranted && !names.isEmpty ? names.joined(separator: " · ") : "—",
            tags: (entry.pane.map { [VaultAuditTag($0)] } ?? []) + outcomeTags(entry, texts: texts))
    }

    private static func outcomeTags(_ entry: VaultAuditEntry, texts: VaultAuditTexts) -> [VaultAuditTag] {
        if case .denied(let code) = entry.outcome {
            return [VaultAuditTag(texts.denied[code] ?? texts.deniedOther(["code": code]), isError: true)]
        }
        let who = VaultAuditTag(entry.hasAgent ? texts.agent : texts.person)
        guard let end = entry.end else { return [who] }
        return [who, exitTag(end, texts: texts), VaultAuditTag(texts.masked(end.replacements))]
    }

    private static func exitTag(_ end: VaultRunEnd, texts: VaultAuditTexts) -> VaultAuditTag {
        if let signal = end.signal {
            return VaultAuditTag(texts.signal(["name": signalNames[signal] ?? String(signal)]))
        }
        let status = end.exitStatus ?? 0
        return VaultAuditTag(texts.exit(["code": String(status)]), isError: status != 0)
    }

    /// `HH:mm:ss`, two digits each.
    private static func clock(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return [parts.hour, parts.minute, parts.second].map { value in
            let number = value ?? 0
            return number < 10 ? "0\(number)" : "\(number)"
        }.joined(separator: ":")
    }
}
