import Foundation
import Testing

@testable import SmaltiCore

/// Spec F10: the draft Neovim writes and the app reads.
@Suite("Review draft")
struct ReviewDraftTests {
    private static let id = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!  // valid literal UUID

    private static let json = """
        {"version":1,"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","comments":[
        {"path":"src/a.ts","side":"head","start":3,"end":5,"quote":["a","b","c"],"text":"ojo"},
        {"path":"b.md","side":"base","start":1,"end":1,"quote":[],"text":"no"}]}
        """

    @Test func decodesTheDraftNeovimWrites() throws {
        let draft = try JSONDecoder().decode(ReviewDraft.self, from: Data(Self.json.utf8))

        #expect(draft.id == Self.id)
        #expect(
            draft.comments == [
                ReviewComment(path: "src/a.ts", side: .head, lines: 3...5, quote: ["a", "b", "c"], text: "ojo"),
                ReviewComment(path: "b.md", side: .base, lines: 1...1, quote: [], text: "no"),
            ])
    }

    @Test func otherVersionIsRejected() {
        let other = Self.json.replacingOccurrences(of: "\"version\":1", with: "\"version\":2")

        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ReviewDraft.self, from: Data(other.utf8)) }
    }

    @Test func endBeforeStartIsRejected() {
        let wrong = Self.json.replacingOccurrences(of: "\"start\":3,\"end\":5", with: "\"start\":5,\"end\":3")

        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ReviewDraft.self, from: Data(wrong.utf8)) }
    }

    @Test func encodesWithStartAndEnd() throws {
        let comment = ReviewComment(path: "a", side: .head, lines: 2...4, quote: [], text: "t")

        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(comment)) as? [String: Any]

        #expect(object?["start"] as? Int == 2)
        #expect(object?["end"] as? Int == 4)
    }

    @Test func changedFileIsTextUnlessSaid() {
        #expect(ChangedFile(path: "a", status: .modified).isBinary == false)
    }

    @Test func emptyChangeSetIsEmpty() {
        let set = ReviewChangeSet(
            root: "/r", headBranch: "x", baseBranch: "main", baseRevision: "a", headRevision: "a", files: [],
            uncommittedCount: 3)

        #expect(set.isEmpty)
    }
}
