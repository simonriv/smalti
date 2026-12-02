import AppKit
import SmaltiCore

/// The recovery copy's file (spec F11): the save and open panels, and the bytes in and out. The file is already
/// sealed with the passphrase; it is written owner-only. In Debug builds, UI tests replace each panel with a launch
/// argument (`-SmaltiExportDirectory`, `-SmaltiImportFile`), as layouts do.
@MainActor
final class VaultRecoveryFiles {
    private static let exportDirectoryKey = "SmaltiExportDirectory"
    private static let importFileKey = "SmaltiImportFile"
    static let fileExtension = "smaltivault"
    private static let ownerOnly: Int16 = 0o600

    func save(_ bytes: [UInt8], from window: NSWindow, done: @escaping (Result<String, VaultError>) -> Void) {
        let name = "Smalti-recovery." + Self.fileExtension  // strings-catalog: keep
        if let folder = Self.testValue(Self.exportDirectoryKey) {
            return done(write(bytes, to: URL(filePath: folder).appending(path: name)))
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                done(self.write(bytes, to: url))
            }
        }
    }

    func chooseFile(in window: NSWindow, then use: @escaping (URL) -> Void) {
        if let path = Self.testValue(Self.importFileKey) { return use(URL(filePath: path)) }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { use(url) }
        }
    }

    func read(_ file: URL) throws(VaultError) -> [UInt8] {
        do {
            return Array(try Data(contentsOf: file))
        } catch {
            throw .unreadable(operation: "read \(file.path(percentEncoded: false))", cause: error.localizedDescription)
        }
    }

    private func write(_ bytes: [UInt8], to file: URL) -> Result<String, VaultError> {
        let path = file.path(percentEncoded: false)
        do {
            try Data(bytes).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: Self.ownerOnly], ofItemAtPath: path)
            return .success(path)
        } catch {
            return .failure(.unreadable(operation: "write \(path)", cause: error.localizedDescription))
        }
    }

    private static func testValue(_ key: String) -> String? {
        #if DEBUG
            UserDefaults.standard.string(forKey: key)
        #else
            nil
        #endif
    }
}
