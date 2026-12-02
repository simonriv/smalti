import Foundation

/// F11 (C9): the Observatory's transcripts with each tool's arguments passed through the vault's masker before
/// they are shown. The index on disk is the wrapped source's; this decorator only changes what reaches the screen.
public struct MaskedTranscripts: AgentTranscripts {
    private let source: any AgentTranscripts
    private let mask: @Sendable (String) -> String

    public init(_ source: any AgentTranscripts, mask: @escaping @Sendable (String) -> String) {
        self.source = source
        self.mask = mask
    }

    public func activity(since: Date) async throws(TranscriptError) -> TranscriptActivity {
        let activity = try await source.activity(since: since)
        return TranscriptActivity(
            sessions: activity.sessions.map { $0.maskingSummaries(mask) }, indexedSince: activity.indexedSince,
            health: activity.health)
    }
}
