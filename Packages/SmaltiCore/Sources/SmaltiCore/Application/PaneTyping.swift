/// Port (F10): writes into a pane as a paste, and optionally presses Return as a key, so a program in bracketed
/// paste mode (Claude Code) receives the text as one message and then submits it.
@MainActor
public protocol PaneTyping: AnyObject {
    func type(_ text: String, submit: Bool, in pane: PaneID)
}
