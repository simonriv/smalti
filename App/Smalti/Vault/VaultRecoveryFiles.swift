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
    private static let ownerOnly: mode_t = 0o600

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
        // Review 2 (M11): created 0600 from the start (never the umask's 0644 for a moment), then renamed over.
        let temporary = file.deletingLastPathComponent().appending(path: ".\(file.lastPathComponent).\(UUID()).tmp")
        let descriptor = open(temporary.path(percentEncoded: false), O_WRONLY | O_CREAT | O_EXCL, Self.ownerOnly)
        guard descriptor >= 0 else { return .failure(Self.failure(path, errno)) }
        let written = bytes.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
        let synced = fsync(descriptor)
        // `close` may change errno: keep the failure's own (final review).
        let writeError = written == bytes.count && synced == 0 ? 0 : errno
        close(descriptor)
        guard writeError == 0, rename(temporary.path(percentEncoded: false), path) == 0 else {
            let code = writeError != 0 ? writeError : errno
            unlink(temporary.path(percentEncoded: false))
            return .failure(Self.failure(path, code))
        }
        return .success(path)
    }

    private static func failure(_ path: String, _ code: Int32) -> VaultError {
        .unreadable(operation: "write \(path)", cause: String(cString: strerror(code)))
    }

    private static func testValue(_ key: String) -> String? {
        #if DEBUG
            UserDefaults.standard.string(forKey: key)
        #else
            nil
        #endif
    }
}
