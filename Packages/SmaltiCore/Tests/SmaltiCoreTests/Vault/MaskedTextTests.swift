import SmaltiCore
import SmaltiCoreTestSupport
import Testing

/// F11 (C9): the timeline paints, copies and searches what the vault's masker leaves.
@Suite("MaskedText")
struct MaskedTextTests {
    private let masker = SecretMasker(
        secrets: [(Array("tok-0123456789".utf8), "smalti://default/KEY")], fingerprints: Fingerprints())

    @Test(arguments: [TranscriptTextContext.display, .copy, .searchSnippet])
    func everyContextIsMasked(context: TranscriptTextContext) {
        let policy = MaskedText { [masker] in masker }

        #expect(policy.shown("export KEY=tok-0123456789", as: context) == "export KEY=smalti://default/KEY")
    }

    @Test func theMaskerIsReadAtEachText() {
        let policy = MaskedText { .empty }

        #expect(policy.shown("tok-0123456789", as: .display) == "tok-0123456789")
    }
}

private struct Fingerprints: SecretFingerprints {
    func fingerprint(_ bytes: ArraySlice<UInt8>) -> [UInt8] { bytes.map { $0 ^ 0x5a } }
}
