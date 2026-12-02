import Foundation
import Testing

@testable import SmaltiCore

/// Spec F10, «Prompt que recibe Claude».
@Suite("Review prompt")
struct ReviewPromptTests {
    private static let changeSet = ReviewChangeSet(
        root: "/tmp/repo", headBranch: "feature/x", baseBranch: "develop", baseRevision: "b0", headRevision: "h1",
        files: [], uncommittedCount: 0)

    private static let twoComments = [
        ReviewComment(
            path: "src/app.ts", side: .head, lines: 12...14,
            quote: ["const total = items.reduce((a, b) => a + b)"],
            text: "Falta el valor inicial: con una lista vacía lanza un error."),
        ReviewComment(
            path: "README.md", side: .base, lines: 40...40, quote: ["## Instalación"], text: "No borres esta sección."),
    ]

    private func compose(_ comments: [ReviewComment], texts: ReviewTexts = .spanish) -> ReviewPrompt {
        ReviewPrompt.compose(
            ReviewPromptInput(command: "git push", changeSet: Self.changeSet, comments: comments),
            overflowPath: "/state/reviews/x-overflow.md", texts: texts)
    }

    @Test func spanishExampleFromTheSpec() {
        let expected = """
            Revisión de Smalti: no ejecutes `git push` todavía. El usuario revisó feature/x frente a develop y dejó 2 comentarios. Corrígelos y vuelve a intentarlo; Smalti pedirá otra revisión.

            1. README.md, línea 40 (versión base, línea borrada)
               > ## Instalación
               No borres esta sección.

            2. src/app.ts, líneas 12–14
               > const total = items.reduce((a, b) => a + b)
               Falta el valor inicial: con una lista vacía lanza un error.
            """

        #expect(compose(Self.twoComments).text == expected)
    }

    @Test func englishExample() {
        let expected = """
            Smalti review: do not run `git push` yet. The user reviewed feature/x against develop and left 2 comments. Address them and try again; Smalti will ask for another review.

            1. README.md, line 40 (base version, deleted line)
               > ## Instalación
               No borres esta sección.

            2. src/app.ts, lines 12–14
               > const total = items.reduce((a, b) => a + b)
               Falta el valor inicial: con una lista vacía lanza un error.
            """

        #expect(compose(Self.twoComments, texts: .english).text == expected)
    }

    @Test func singleCommentIsSingular() {
        #expect(compose([Self.twoComments[0]]).text.contains("dejó 1 comentario."))
    }

    @Test func quoteIsCutToFiveLines() {
        let quote = (1...7).map { "line \($0)" }
        let comment = ReviewComment(path: "a.swift", side: .head, lines: 1...7, quote: quote, text: "x")

        let text = compose([comment]).text

        #expect(text.contains("   > line 5\n   > …\n   x"))
        #expect(!text.contains("line 6"))
    }

    @Test func multilineCommentKeepsEveryLineIndented() {
        let comment = ReviewComment(
            path: "a.swift", side: .head, lines: 3...3, quote: [], text: "uno \"dos\"\ntres")

        #expect(compose([comment]).text.hasSuffix("1. a.swift, línea 3\n   uno \"dos\"\n   tres"))
    }

    @Test func blankLinesInACommentStay() {
        let comment = ReviewComment(path: "a.swift", side: .head, lines: 3...3, quote: [], text: "uno\n\ndos")

        #expect(compose([comment]).text.hasSuffix("   uno\n   \n   dos"))
    }

    @Test func commentsAreOrderedByPathThenLine() {
        let comments = [
            ReviewComment(path: "b", side: .head, lines: 1...1, quote: [], text: "b1"),
            ReviewComment(path: "a", side: .head, lines: 9...9, quote: [], text: "a9"),
            ReviewComment(path: "a", side: .head, lines: 2...2, quote: [], text: "a2"),
        ]

        let text = compose(comments).text

        #expect(text.contains("1. a, línea 2"))
        #expect(text.contains("2. a, línea 9"))
        #expect(text.contains("3. b, línea 1"))
    }

    @Test func noOverflowWhenEverythingFits() {
        #expect(compose(Self.twoComments).overflow == nil)
    }

    @Test func largeReviewStaysUnderTheLimit() {
        let prompt = compose(Self.manyComments)

        #expect(prompt.text.utf8.count <= ReviewPrompt.maximumBytes)
    }

    @Test func largeReviewNamesTheOverflowFile() {
        let prompt = compose(Self.manyComments)
        let shown = prompt.text.components(separatedBy: "\n\n").count - 2

        #expect(prompt.text.hasSuffix("Hay \(300 - shown) comentarios más en /state/reviews/x-overflow.md."))
    }

    @Test func overflowHoldsTheRestNumberedOn() {
        let prompt = compose(Self.manyComments)

        #expect(prompt.overflow?.contains("300. f300, línea 1") == true)
        #expect(prompt.overflow?.contains("1. f001, línea 1") == false)
    }

    @Test func withoutAnOverflowFileTheRestIsCountedAsNotSent() {
        let prompt = ReviewPrompt.compose(
            ReviewPromptInput(command: "git push", changeSet: Self.changeSet, comments: Self.manyComments),
            overflowPath: nil, texts: .spanish)
        let shown = prompt.text.components(separatedBy: "\n\n").count - 2

        #expect(prompt.text.hasSuffix("\(300 - shown) comentarios no cupieron y no se enviaron."))
        #expect(prompt.text.utf8.count <= ReviewPrompt.maximumBytes)
    }

    @Test func limitIsTheGuardInputLimit() {
        #expect(ReviewPrompt.maximumBytes == 65_536)
    }

    private static let manyComments = (1...300).map { index in
        ReviewComment(
            path: String(format: "f%03d", index), side: .head, lines: 1...1, quote: [],
            text: String(repeating: "x", count: 1_000))
    }
}
