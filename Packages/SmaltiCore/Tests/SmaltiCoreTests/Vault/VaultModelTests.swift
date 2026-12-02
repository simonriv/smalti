import Foundation
import SmaltiCore
import Testing

/// Spec F11: the vault's own bookkeeping (review-1 mutation survivors).
@Suite("Vault model")
struct VaultModelTests {
    private let shop = ProjectKey(path: "/old/shop")
    private let acme = ProjectKey(path: "/dev/acme")
    private let t0 = Date(timeIntervalSince1970: 1_000)

    private func ref(_ text: String) -> SecretReference { SecretReference(parsing: text)! }

    @Test func removingOneSecretKeepsItsNeighbour() {
        var vault = Vault()
        vault.set(Array("a-value".utf8), for: ref("smalti://default/A"), in: acme, at: t0)
        vault.set(Array("b-value".utf8), for: ref("smalti://default/B"), in: acme, at: t0)

        vault.remove(ref("smalti://default/A"), in: acme)

        #expect(vault.projects[acme]?[VaultEnvironment.standard]?.keys.map(\.raw) == ["B"])
    }

    @Test func removingAnEnvironmentsLastSecretKeepsTheOtherEnvironment() {
        var vault = Vault()
        vault.set(Array("a-value".utf8), for: ref("smalti://default/A"), in: acme, at: t0)
        vault.set(Array("b-value".utf8), for: ref("smalti://prod/B"), in: acme, at: t0)

        vault.remove(ref("smalti://default/A"), in: acme)

        #expect(vault.projects[acme]?.keys.map(\.raw) == ["prod"])
    }

    @Test func removingTheLastSecretForgetsTheProject() {
        var vault = Vault()
        vault.set(Array("a-value".utf8), for: ref("smalti://default/A"), in: acme, at: t0)

        vault.remove(ref("smalti://default/A"), in: acme)

        #expect(vault.projects[acme] == nil)
    }

    @Test func reassigningKeepsTheNewerValueOnAClash() {
        var vault = Vault()
        vault.set(Array("old-newer".utf8), for: ref("smalti://default/A"), in: shop, at: t0 + 10)
        vault.set(Array("cur-older".utf8), for: ref("smalti://default/A"), in: acme, at: t0)
        vault.set(Array("old-older".utf8), for: ref("smalti://default/B"), in: shop, at: t0)
        vault.set(Array("cur-newer".utf8), for: ref("smalti://default/B"), in: acme, at: t0 + 10)

        vault.move(shop, to: acme)

        #expect(vault.record(ref("smalti://default/A"), in: acme)?.value == Array("old-newer".utf8))
        #expect(vault.record(ref("smalti://default/B"), in: acme)?.value == Array("cur-newer".utf8))
    }

    @Test func environmentsSortByName() throws {
        let dev = try #require(VaultEnvironment("dev"))
        let prod = try #require(VaultEnvironment("prod"))

        #expect(dev < prod)
        #expect(!(prod < dev))
        #expect(!(dev < dev))
    }

    @Test func anEmptyPartIsNotAReference() {
        #expect(SecretReference(parsing: "smalti://default//A") == nil)
    }

    @Test func aPercentAtTheEndOfAPasswordStaysAsWritten() {
        #expect(
            SecretVariants.fragments(of: Array("postgres://u:pass1234%4@h/db".utf8)).contains(Array("pass1234%4".utf8)))
    }

    @Test func aMaskerPrefersTheLongerSecretAtTheSameStart() {
        let masker = SecretMasker(
            secrets: [
                (Array("abcdef-123".utf8), "smalti://d/SHORT"), (Array("abcdef-123456".utf8), "smalti://d/LONG"),
            ],
            fingerprints: PlainFingerprints())

        #expect(masker.masked("x abcdef-123456 y") == "x smalti://d/LONG y")
    }

    @Test func aPatternFinishedInsideTheEchoLetsTheNextBytesThrough() {
        var masker = OutputMasker(patterns: [
            MaskPattern(bytes: Array("xy".utf8), replacement: Array("R".utf8)),
            MaskPattern(bytes: Array("xyz".utf8), replacement: Array("S".utf8)),
        ])

        var out = masker.feed(Array("xy".utf8))
        out += masker.flushHeld()
        out += masker.feed(Array("q".utf8))
        out += masker.feed(Array("hello".utf8))

        #expect(String(decoding: out, as: UTF8.self) == "Rqhello")
    }
}

private struct PlainFingerprints: SecretFingerprints {
    func fingerprint(_ bytes: ArraySlice<UInt8>) -> [UInt8] { bytes.map { $0 ^ 0x33 } }
}
