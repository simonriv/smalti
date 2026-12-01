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
        digest: "9f2c1a904d3e4b7a9c112f6e5d4c3b2a9f2c1a904d3e4b7a9c112f6e5d4c3b2a",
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

    /// Final review (M1): a file that exists but cannot be read is not taken as empty, nor written over.
    @Test func fileWithoutReadPermissionIsAnErrorAndIsKept() throws {
        let store = FileApprovedCommands(directory: directory)
        try store.replace(with: [entry])
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path) }
        let fresh = FileApprovedCommands(directory: directory)

        #expect(throws: ApprovedCommandsError.self) { try fresh.all() }
        #expect(throws: ApprovedCommandsError.self) { try fresh.replace(with: []) }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        #expect(try fresh.all() == [entry])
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
}

/// Review 1 of A1 (M3): a keyed digest, so a weak password cannot be guessed from the file alone.
@Suite("Keyed command digest", .serialized)
struct KeyedCommandDigestTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "smalti-digest-\(UUID())")

    @Test func digestIsNotThePlainHash() throws {
        let digest = try KeyedCommandDigest(directory: directory).digest("abc")

        // SHA-256 of "abc" without a key.
        #expect(digest != "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(digest.count == 64)
    }

    @Test func sameInstallGivesTheSameDigest() throws {
        let first = try KeyedCommandDigest(directory: directory).digest("pnpm db:push")

        #expect(try KeyedCommandDigest(directory: directory).digest("pnpm db:push") == first)
    }

    @Test func anotherInstallGivesAnotherDigest() throws {
        let other = FileManager.default.temporaryDirectory.appending(path: "smalti-digest-\(UUID())")

        #expect(
            try KeyedCommandDigest(directory: directory).digest("pnpm db:push")
                != KeyedCommandDigest(directory: other).digest("pnpm db:push"))
    }

    /// Final review (M2): a key that exists but cannot be read is an error, never silently replaced.
    @Test func unreadableKeyIsAnErrorAndIsKept() throws {
        let first = try KeyedCommandDigest(directory: directory).digest("x")
        let key = directory.appending(path: "approved-commands.key").path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: key)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: key) }

        #expect {
            try KeyedCommandDigest(directory: directory).digest("x")
        } throws: { error in
            guard case ApprovedCommandsError.unreadable(let at, _) = error else { return false }
            return at == key
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: key)
        #expect(try KeyedCommandDigest(directory: directory).digest("x") == first)
    }

    @Test func keyIsOwnerOnly() throws {
        _ = try KeyedCommandDigest(directory: directory).digest("x")

        let key = directory.appending(path: "approved-commands.key").path(percentEncoded: false)
        #expect((try FileManager.default.attributesOfItem(atPath: key)[.posixPermissions] as? Int) == 0o600)
    }
}
