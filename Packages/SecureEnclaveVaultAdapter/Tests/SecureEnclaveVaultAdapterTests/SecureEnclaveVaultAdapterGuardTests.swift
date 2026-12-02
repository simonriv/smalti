import Foundation
import Testing

/// Spec F11: only this adapter talks to LocalAuthentication, CommonCrypto and the Secure Enclave.
@Suite("SecureEnclaveVaultAdapter guard")
struct SecureEnclaveVaultAdapterGuardTests {
    private static let skipped = ["/.build/", "/build/", "/.git/", "/vendor/", "/.superpowers/", "/Tests/", "UITests/"]
    private let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    @Test(arguments: ["import LocalAuthentication", "import CommonCrypto", "SecureEnclave."])
    func onlyThisAdapterUses(_ marker: String) {
        let users = sources().filter { file in
            !relative(file).hasPrefix("Packages/SecureEnclaveVaultAdapter/")
                && (try? String(contentsOf: file, encoding: .utf8))?.contains(marker) == true
        }

        #expect(users.isEmpty, "\(marker): \(users.map(relative))")
    }

    @Test func guardSeesTheAdapter() {
        #expect(sources().contains { relative($0).hasPrefix("Packages/SecureEnclaveVaultAdapter/Sources/") })
    }

    private func sources() -> [URL] {
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        return (walker?.allObjects as? [URL] ?? []).filter { url in
            url.pathExtension == "swift" && !Self.skipped.contains(where: url.path.contains)
        }
    }

    private func relative(_ url: URL) -> String {
        String(url.path.dropFirst(root.path.count + 1))
    }
}
