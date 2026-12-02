import Foundation
import SmaltiCore
import Testing

/// Review 2 (I1): each `smalti run` call from asking to ending, so a grant that arrives after its CLI left is
/// audited at once and never kept.
@Suite("Vault calls")
struct VaultCallsTests {
    private let id = UUID()

    @Test func aGrantIsKeptUntilItsEnd() {
        var calls = VaultCalls<String>()
        calls.asked(id)

        #expect(calls.granted("grant", to: id) == .keep)
        #expect(!calls.isEmpty, "a running call")
        #expect(calls.ended(id) == "grant")
        #expect(calls.ended(id) == nil)
    }

    @Test func aGrantAfterTheEndIsFinishedAtOnce() {
        var calls = VaultCalls<String>()
        calls.asked(id)

        #expect(calls.ended(id) == nil)
        #expect(calls.granted("grant", to: id) == .finishNow)
        #expect(calls.ended(id) == nil)
        #expect(calls.isEmpty)
    }

    @Test func aRefusalForgetsTheCall() {
        var calls = VaultCalls<String>()
        calls.asked(id)

        calls.refused(id)

        #expect(calls.isEmpty)
    }
}
