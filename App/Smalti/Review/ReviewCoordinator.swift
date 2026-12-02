import Foundation
import NeovimAdapter
import OSLog
import SmaltiCore

/// What the review coordinator needs from the window that holds a pane.
@MainActor
protocol ReviewHost: AnyObject {
    /// Opens a pane next to `beside`, in its workspace, running `command` in `directory`; nil when it could not.
    func openReviewPane(command: String, directory: WorkingDirectory, beside: PaneID) -> PaneID?
    func closeReviewPane(_ pane: PaneID)
    func isFocused(_ pane: PaneID) -> Bool
    @discardableResult func activate(_ pane: PaneID) -> Bool
    func report(_ text: String)
}

/// F10, the review before integrating on screen: opens Smalti's Neovim review mode next to the agent's pane when a
/// review waits (or is reopened), closes it once decided, and types a late outcome into the agent's pane.
@MainActor
final class ReviewCoordinator {
    struct Settings {
        /// Finds a Neovim 0.10 or later; asked once, the first time a review opens (review 2: never at launch).
        let findNvim: @Sendable () async -> String?
        let cli: URL
        let socketDirectory: String
        let reviewsDirectory: URL
        /// The draft Neovim writes, where `ReviewDrafts` reads it (one source for the path).
        let draftPath: (UUID) -> String
        let colors: () -> ReviewManifest.Colors
    }

    /// What the coordinator acts through: typing into a pane, and the window holding a pane.
    struct Ports {
        let typing: any PaneTyping
        let host: (PaneID) -> ReviewHost?
    }

    private let reviews: IntegrationReviews
    private let settings: Settings
    private let typing: any PaneTyping
    /// The window holding a pane, if any still does.
    private let host: (PaneID) -> ReviewHost?
    private var editors: [UUID: PaneID] = [:]
    /// nil until asked; then the Neovim found, or `.some(nil)` when there is none.
    private var nvim: String??
    private var manifests: [UUID: String] = [:]
    /// Called when whether a Neovim exists becomes known: the cards repaint.
    var onEditorKnown: (() -> Void)?

    init(reviews: IntegrationReviews, settings: Settings, ports: Ports) {
        self.reviews = reviews
        self.settings = settings
        typing = ports.typing
        host = ports.host
    }

    /// False only once a lookup found no Neovim: the card then says how to decide without one.
    var hasEditor: Bool { nvim.map { $0 != nil } ?? true }

    func handle(_ change: ReviewChange) {
        switch change {
        case .waiting(let review), .reopen(let review): open(review)
        case .decided(let id, let pane):
            closeEditor(of: id, focusing: pane)
            // Review 2: the manifest of a decided review is no longer needed.
            if let manifest = manifests.removeValue(forKey: id) {
                try? FileManager.default.removeItem(atPath: manifest)
            }
        case .closed(let review): closeEditor(of: review.id, focusing: review.pane)
        case .deliver(let text, let pane): typing.type(text, submit: true, in: pane)
        case .problem(let pane, let message): host(pane)?.report(message)
        case .expired, .rescheduled: break
        }
    }

    /// The review pane of `id`, if it is open.
    func editor(of id: UUID) -> PaneID? { editors[id] }

    /// The panes every window still has: a review pane gone is a review closed without deciding.
    func retain(_ panes: Set<PaneID>) {
        for (id, editor) in editors where !panes.contains(editor) {
            editors[id] = nil
            reviews.close(id)
        }
    }

    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "smalti", category: "review")

    private func open(_ review: PendingReview) {
        guard let found = nvim else {
            Task { [weak self, settings] in
                let resolved = await settings.findNvim()
                guard let self else { return }
                nvim = .some(resolved)
                onEditorKnown?()
                if let current = reviews.allPending.first(where: { $0.id == review.id }) { open(current) }
            }
            return
        }
        guard editors[review.id] == nil, let set = review.changeSet, let nvim = found,
            let host = host(review.pane), let directory = try? WorkingDirectory(path: set.root)
        else {
            logger.notice(
                "review not opened: editor \(found != nil), changes \(review.changeSet != nil), host \(self.host(review.pane) != nil)"
            )
            return
        }
        let manifestPath = settings.reviewsDirectory.appending(path: "\(review.id.uuidString)-manifest.json")
            .path(percentEncoded: false)
        let manifest = ReviewManifest(
            id: review.id, changeSet: set,
            setup: .init(
                draft: settings.draftPath(review.id), cli: settings.cli.path(percentEncoded: false), texts: .current,
                colors: settings.colors()))
        do {
            try ReviewLaunch.write(manifest, to: manifestPath)
            let socket = try EditorSocketPath.make(directory: settings.socketDirectory, pane: PaneID())
            let command = ReviewLaunch.command(nvim: nvim, socket: socket, manifestPath: manifestPath)
            manifests[review.id] = manifestPath
            guard let pane = host.openReviewPane(command: command, directory: directory, beside: review.pane) else {
                return
            }
            editors[review.id] = pane
            reviews.editorOpened(pane, for: review.id)
        } catch {
            logger.error("review pane failed: \(String(describing: error), privacy: .public)")
            host.report(ReviewTexts.current.paneFailed)
        }
    }

    /// Closes the review pane; the focus goes back to the agent only if it was on the review (review 2).
    private func closeEditor(of id: UUID, focusing agent: PaneID) {
        guard let editor = editors.removeValue(forKey: id) else { return }
        let wasFocused = host(editor)?.isFocused(editor) ?? false
        host(editor)?.closeReviewPane(editor)
        if wasFocused { host(agent)?.activate(agent) }
    }
}

extension ReviewManifest.Colors {
    /// The review's colors from the theme's tokens (spec F10, «Huecos de diseño»): the accent for comments, the
    /// terminal's foreground and secondary text, and the diff backgrounds as the ANSI green, red and blue laid over
    /// the ANSI black at a quarter.
    static func from(_ theme: Theme) -> ReviewManifest.Colors {
        let palette = theme.terminal.palette
        let base = palette.first ?? theme.terminal.foreground
        let tint = { (index: Int) in base.mixed(with: palette.indices.contains(index) ? palette[index] : base) }
        return ReviewManifest.Colors(
            accent: theme.accent.hexString, added: tint(2).hexString, deleted: tint(1).hexString,
            changed: tint(4).hexString, text: theme.terminal.foreground.hexString,
            muted: theme.text.secondary.hexString)
    }
}

extension RGBAColor {
    /// A quarter of `other` over this color, opaque.
    fileprivate func mixed(with other: RGBAColor) -> RGBAColor {
        let blend = { (from: UInt8, to: UInt8) in UInt8((Int(from) * 3 + Int(to)) / 4) }
        return RGBAColor(
            red: blend(red, other.red), green: blend(green, other.green), blue: blend(blue, other.blue), alpha: 1)
    }
}
