import Testing

@testable import SmaltiCore

/// Spec F11: `smalti://<entorno>/<NOMBRE>` in a `.env`.
@Suite("Secret references")
struct SecretReferenceTests {
    @Test func parsesEnvironmentAndName() throws {
        let reference = try #require(SecretReference(parsing: "smalti://prod/DATABASE_URL"))

        #expect(reference.environment.raw == "prod")
        #expect(reference.name.raw == "DATABASE_URL")
    }

    @Test func textRoundTrips() throws {
        let reference = try #require(SecretReference(parsing: "smalti://staging.eu/API-KEY_2"))

        #expect(reference.text == "smalti://staging.eu/API-KEY_2")
    }

    @Test(arguments: [
        "smalti://prod", "smalti:///X", "smalti://prod/", "smalti://pr od/X", "smalti://prod/X/Y", "SMALTI://prod/X",
        "", "\"smalti://prod/X\"", "smalti://prod/X ", "smalti:/prod/X", "smalti://próximo/X",
    ])
    func rejectsMalformed(_ text: String) {
        #expect(SecretReference(parsing: text) == nil)
    }

    @Test func namesAllowTheDocumentedCharacters() {
        #expect(SecretName("A-b.c_9") != nil)
        #expect(SecretName("") == nil)
        #expect(SecretName("a/b") == nil)
    }

    @Test func standardEnvironmentIsDefault() {
        #expect(VaultEnvironment.standard.raw == "default")
    }

    @Test func referencesWithSameTextAreEqual() {
        #expect(SecretReference(parsing: "smalti://a/B") == SecretReference(parsing: "smalti://a/B"))
        #expect(SecretReference(parsing: "smalti://a/B") != SecretReference(parsing: "smalti://b/B"))
    }
}
