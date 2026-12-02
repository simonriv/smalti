import Foundation
import SmaltiCore
import SmaltiCoreTestSupport
import Testing

/// F11 (C9): the Observatory shows a tool's arguments only after the vault's masker.
@Suite("MaskedTranscripts")
struct MaskedTranscriptsTests {
    private let at = Date(timeIntervalSince1970: 1_000)

    private func session() -> SessionActivity {
        SessionActivity(sessionID: "s").folding([
            .toolStarted(ToolStart(id: "t", name: "Bash", input: ["command": "curl -H tok-0123456789"], at: at)),
            .toolFinished(ToolFinish(id: "t", isError: false, exitCode: 0, diff: nil, at: at)),
        ])
    }

    @Test func recentToolSummariesAreMasked() async throws {
        let masked = MaskedTranscripts(
            FakeAgentTranscripts(sessions: [session()]),
            mask: { $0.replacingOccurrences(of: "tok-0123456789", with: "smalti://default/KEY") })

        let activity = try await masked.activity(since: .distantPast)

        #expect(activity.sessions.first?.recentTools.map(\.summary) == ["curl -H smalti://default/KEY"])
        #expect(activity.sessions.first?.sessionID == "s")
    }
}
