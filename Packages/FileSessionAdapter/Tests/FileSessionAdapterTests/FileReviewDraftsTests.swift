import Foundation
import SmaltiCore
import Testing

@testable import FileSessionAdapter

/// Spec F10: the review draft Neovim writes in `<state>/reviews`, and the overflow file.
@MainActor
@Suite("Review drafts on disk")
struct FileReviewDraftsTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "smalti-drafts-\(UUID().uuidString)")
    private let id = UUID()

    private var drafts: FileReviewDrafts { FileReviewDrafts(directory: directory) }

    private func writeDraft(_ text: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(filePath: drafts.draftPath(for: id)))
    }

    @Test func pathsLiveInTheDirectory() {
        let root = directory.path(percentEncoded: false)

        #expect(drafts.draftPath(for: id) == root + "/" + id.uuidString + ".json")
        #expect(drafts.overflowPath(for: id) == root + "/" + id.uuidString + "-overflow.md")
    }

    @Test func noDraftYetIsNil() throws {
        #expect(try drafts.read(id) == nil)
    }

    @Test func readsTheDraftNeovimWrote() throws {
        try writeDraft(
            #"{"version":1,"id":"\#(id.uuidString)","comments":[{"path":"a","side":"head","start":1,"end":2,"quote":["x","y"],"text":"t"}]}"#
        )

        #expect(
            try drafts.read(id)
                == ReviewDraft(
                    id: id,
                    comments: [ReviewComment(path: "a", side: .head, lines: 1...2, quote: ["x", "y"], text: "t")]
                ))
    }

    @Test func corruptDraftIsUnreadable() throws {
        try writeDraft("{\"version\":1,")

        #expect(throws: ReviewDraftsError.self) { try drafts.read(id) }
    }

    @Test func overflowIsWrittenOwnerOnly() throws {
        try drafts.writeOverflow("rest", for: id)

        let path = drafts.overflowPath(for: id)
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        #expect(String(decoding: try Data(contentsOf: URL(filePath: path)), as: UTF8.self) == "rest")
        #expect(attributes[.posixPermissions] as? Int == 0o600)
    }

    @Test func directoryIsOwnerOnly() throws {
        try drafts.writeOverflow("rest", for: id)

        let attributes = try FileManager.default.attributesOfItem(atPath: directory.path(percentEncoded: false))
        #expect(attributes[.posixPermissions] as? Int == 0o700)
    }

    @Test func removeDropsTheDraftAndKeepsTheOverflow() throws {
        try writeDraft(#"{"version":1,"id":"\#(id.uuidString)","comments":[]}"#)
        try drafts.writeOverflow("rest", for: id)

        drafts.remove(id)

        #expect(!FileManager.default.fileExists(atPath: drafts.draftPath(for: id)))
        #expect(FileManager.default.fileExists(atPath: drafts.overflowPath(for: id)))
    }
}
