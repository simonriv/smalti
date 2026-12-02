import Foundation
import SmaltiCore
import Testing

@testable import GhosttyAdapter

/// Spec F10: the late review outcome reaches Claude as a bracketed paste followed by a real Return key.
@MainActor
@Suite("Typing into a pane", .serialized)
struct PaneTypingTests {
    private func bytes(after typing: (GhosttyTerminalEngine, PaneID) -> Void) async throws -> String {
        try TestGhostty.initialize()
        let config = try GhosttyConfig.load(
            text: GhosttyConfigText.render(Theme.obsidian.terminal),
            writingTo: FileManager.default.temporaryDirectory.appending(path: "smalti-type-\(UUID()).conf"))
        let engine = GhosttyTerminalEngine(runtime: try GhosttyRuntime(config: config, texts: .spanish))
        let output = FileManager.default.temporaryDirectory.appending(path: "smalti-type-\(UUID()).txt")
        let script = #"printf '\033[?2004h'; stty raw -echo; dd bs=1 count=17 2>/dev/null | od -c > "$OUT"; sleep 5"#
        let pane = PaneID()
        try engine.open(
            TerminalSessionSpec(
                workingDirectory: try WorkingDirectory(path: "/tmp"),
                command: .custom("/bin/sh -c '\(script.replacingOccurrences(of: "'", with: #"'\''"#))'"),
                environment: ["OUT": output.path(percentEncoded: false)]), as: pane)
        defer { engine.close(pane) }
        try await Task.sleep(for: .milliseconds(500))

        typing(engine, pane)

        var dump = ""
        for _ in 0..<60 where dump.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
            dump = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
        }
        return dump
    }

    @Test func textArrivesAsABracketedPasteThenReturn() async throws {
        let dump = try await bytes { engine, pane in engine.type("hola", submit: true, in: pane) }

        // od prints 16 bytes per line: the paste fills the first, Return is the 17th byte.
        #expect(dump.contains("033   [   2   0   0   ~   h   o   l   a 033   [   2   0   1   ~\n"), "\(dump)")
        #expect(dump.contains("0000020   \\r"), "\(dump)")
    }
}
