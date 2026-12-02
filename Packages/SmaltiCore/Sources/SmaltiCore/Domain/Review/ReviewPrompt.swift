/// What the prompt is made of: the held command, what was reviewed and the comments.
public struct ReviewPromptInput: Equatable, Sendable {
    public let command: String
    public let changeSet: ReviewChangeSet
    public let comments: [ReviewComment]

    public init(command: String, changeSet: ReviewChangeSet, comments: [ReviewComment]) {
        self.command = command
        self.changeSet = changeSet
        self.comments = comments
    }
}

/// The prompt Claude reads as the reason of the `deny` (spec F10): one numbered block per comment with its file,
/// lines, up to five quoted lines and the comment as written. Whatever does not fit the guard's limit goes to a
/// separate file the prompt names.
public struct ReviewPrompt: Equatable, Sendable {
    public static let maximumQuoteLines = 5
    public static let maximumBytes = ScreenToolUse.maximumInputBytes
    /// Room kept for the closing line that names the overflow file.
    static let closingReserve = 1_024

    public let text: String
    public let overflow: String?

    /// Without `overflowPath` (it could not be written), the comments left out are only counted.
    public static func compose(_ input: ReviewPromptInput, overflowPath: String?, texts: ReviewTexts) -> ReviewPrompt {
        let ordered = input.comments.sorted { ($0.path, $0.lines.lowerBound) < ($1.path, $1.lines.lowerBound) }
        let blocks = ordered.enumerated().map { block($1, number: $0 + 1, texts: texts) }
        let header = texts.prompt([
            "command": input.command, "branch": input.changeSet.headBranch, "base": input.changeSet.baseBranch,
            "comments": texts.comments(blocks.count),
        ])
        let whole = ([header] + blocks).joined(separator: "\n\n")
        guard whole.utf8.count > maximumBytes else { return ReviewPrompt(text: whole, overflow: nil) }
        var shown = header
        var count = 0
        for block in blocks {
            let next = shown + "\n\n" + block
            guard next.utf8.count + closingReserve <= maximumBytes else { break }
            shown = next
            count += 1
        }
        let rest = blocks.dropFirst(count)
        let closing = overflowPath.map { texts.more(rest.count, ["path": $0]) } ?? texts.notSent(rest.count)
        return ReviewPrompt(text: shown + "\n\n" + closing, overflow: rest.joined(separator: "\n\n"))
    }

    private static func block(_ comment: ReviewComment, number: Int, texts: ReviewTexts) -> String {
        let lines = comment.lines
        var title =
            lines.count == 1
            ? texts.lineSingle(["path": comment.path, "line": String(lines.lowerBound)])
            : texts.lineRange(
                ["path": comment.path, "start": String(lines.lowerBound), "end": String(lines.upperBound)])
        if comment.side == .base { title += " " + texts.baseSide }
        var body = comment.quote.prefix(maximumQuoteLines).map { "   > " + $0 }
        if comment.quote.count > maximumQuoteLines { body.append("   > …") }
        body += comment.text.split(separator: "\n", omittingEmptySubsequences: false).map { "   " + $0 }
        return (["\(number). " + title] + body).joined(separator: "\n")
    }
}
