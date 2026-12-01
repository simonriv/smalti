import Foundation
import SmaltiCore
import Testing

@testable import FileSessionAdapter

/// Spec F7.5 A1: `approved-commands.json` in Smalti's state, with digests and redacted text only.
@MainActor
@Suite("Approved commands file", .serialized)
struct FileApprovedCommandsTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "smalti-approved-\(UUID())")
    private var file: URL { directory.appending(path: "approved-commands.json") }
    private var path: String { file.path(percentEncoded: false) }

    private let entry = ApprovedCommand(
        project: "/Users/u/dev/rizaria", rule: "scripts de paquete (db:push)", environment: .production,
        digest: SHA256CommandDigest().digest("pnpm db:push postgres://u:secreto@db.x.io/app"),
        display: "pnpm db:push postgres://u:•••@db.x.io/app")

    @Test func missingFileHasNothing() throws {
        #expect(try FileApprovedCommands(directory: directory).all().isEmpty)
    }

    @Test func roundTripsCommands() throws {
        let store = FileApprovedCommands(directory: directory)

        try store.replace(with: [entry])

        #expect(try FileApprovedCommands(directory: directory).all() == [entry])
    }

    @Test func fileHoldsNoRawCommand() throws {
        try FileApprovedCommands(directory: directory).replace(with: [entry])

        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(!text.contains("secreto"))
        #expect(!text.contains("u:secreto@"))
        #expect(text.contains(#""version":1"#))
    }

    @Test func fileIsOwnerOnly() throws {
        try FileApprovedCommands(directory: directory).replace(with: [entry])

        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
    }

    /// Review focus 4: an unreadable file is an error, and it is not written over.
    @Test func unreadableFileIsATypedErrorAndIsNotOverwritten() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("{roto".utf8).write(to: file)
        let store = FileApprovedCommands(directory: directory)

        #expect {
            try store.all()
        } throws: { error in
            guard case ApprovedCommandsError.unreadable(let at, _) = error else { return false }
            return at == path
        }
        #expect(throws: ApprovedCommandsError.self) { try store.replace(with: [entry]) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "{roto")
    }

    @Test func otherVersionIsUnsupportedAndKept() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let newer = #"{"version":2,"commands":[]}"#
        try Data(newer.utf8).write(to: file)
        let store = FileApprovedCommands(directory: directory)

        #expect(throws: ApprovedCommandsError.unsupportedVersion(path: path)) { try store.all() }
        #expect(throws: ApprovedCommandsError.unsupportedVersion(path: path)) { try store.replace(with: []) }
        #expect(try String(contentsOf: file, encoding: .utf8) == newer)
    }

    @Test func digestIsSHA256InHex() {
        #expect(
            SHA256CommandDigest().digest("abc")
                == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}
