import AppKit
import AntigravityHarnessAdapter
import ClaudeHarnessAdapter
import CodexHarnessAdapter
import ClaudeTelemetryAdapter
import DarwinMetricsAdapter
import DarwinProcessesAdapter
import DiagnosticsAdapter
import FigCompletionAdapter
import FileSessionAdapter
import GhosttyAdapter
import ImageIOAdapter
import NeovimAdapter
import IPCAdapter
import OllamaAdapter
import OpenCodeHarnessAdapter
import ProjectContextAdapter
import UserNotificationsAdapter
import OSLog
import OTLPReceiverAdapter
import SecureEnclaveVaultAdapter
import SmaltiCore
import SparkleUpdatesAdapter
import TOMLConfigAdapter

/// Composition root: the only place that builds infrastructure and wires it to the UI.
@MainActor
final class AppComposition {
    private let logger = Logger(subsystem: AppIdentity.current.bundleIdentifier, category: "engine")
    private var runtime: GhosttyRuntime?
    /// F5: the one Appearance document every window's panel edits.
    private var appearance: AppearanceSession?
    /// F7.7: whether the welcome card was seen, next to the session in this build's state directory.
    private var welcomeRecord: FileWelcomeRecord?
    /// F5 "Solo símbolo": a pane's prompt context for its header (from `RenderPrompt`).
    private var promptHeader: ((PaneID) -> String?)?
    private var engine: GhosttyTerminalEngine?
    private var sessionKeeper: SessionKeeper?
    /// F4.5: every window, in opening order, and the one in front (the last key window).
    private var compositions: [WindowComposition] = []
    private var frontID: WindowID?
    private var front: WindowComposition? { compositions.first { $0.id == frontID } ?? compositions.last }
    private var controller: TilingController? { front?.controller }
    /// What every window's controller is built with; set once the engine exists.
    private var controllerDependencies: TilingController.Dependencies?
    private var configStore: TOMLConfigStore?
    private var restorePreferences: (any RestorePreferenceStore)?
    private var configFile: URL?
    private var mainMenu: MainMenu?
    private let secureInput = SecureInput()
    /// F11: what the vault knows, for everything Smalti keeps or shows (scrollback, timeline, Observatory, logs).
    private let secretMasker = SharedSecretMasker()
    private lazy var diagnostics: any DiagnosticLog = OSLogDiagnostics(
        subsystem: AppIdentity.current.bundleIdentifier, mask: { [secretMasker] in secretMasker.masked($0) })
    /// ⌘+ ⌘− ⌘0 over `font_size`, for every pane of every window (F4.5).
    private var fontScale = FontScale(base: 13)
    private var stateDirectoryForTests: String?
    private var telemetry: UnixSocketTelemetry?
    private var vault: VaultCoordinator?
    private var vaultPanel: VaultPanelController.Dependencies?
    private var vaultMigration: MigrationController.Dependencies?
    private var vaultSleep: VaultLockObserver?
    private var observatory: ObservatoryRefresher?
    private var input: InputCoordinator?
    private var completionMenu: CompletionMenuController?
    private var historyPalette: HistoryPaletteController?
    private var transcripts: ClaudeTranscripts?
    private var harnesses = HarnessRegistry([])
    /// F9: the transcripts the timeline reads (Claude Code and Codex), from the homes `LaunchSettings` resolved.
    private var timelineSources = TranscriptSources(sessions: [], projects: [])
    /// F6: claudecode.nvim is installed right now (`--ide` for the Claude sessions Smalti relaunches).
    private var connectsEditor: () -> Bool = { false }
    private var captures: HarnessCaptures?
    /// F7: Claude Code's telemetry from the panes, through the local OTLP receiver.
    private var claudeTelemetry: CollectTelemetry?
    /// F7: export and import of saved layouts as portable files.
    private var layoutSharing: LayoutSharing?
    /// F8.5: projects across windows.
    private var projects: ProjectsCoordinator?
    private var reportedTelemetryFailure: String?
    /// F7.5: the commands the panes' agents wait to have approved, shared by every window.
    private var approvals: AgentApprovals?
    /// F7.6: the updater; nil in Smalti Dev unless a UI test passes `-SmaltiUpdateFeedURL`.
    private let updates = AppComposition.makeUpdates()
    private var approvalTimer: Timer?
    /// F10: the reviews before integrating, their Neovim panes and their deadline.
    private var reviews: IntegrationReviews?
    private var reviewCoordinator: ReviewCoordinator?
    private var reviewTimer: Timer?
    private var reviewDrafts: FileReviewDrafts?
    /// A1 (tests): `-SmaltiDelegateAfterSeconds`, which wins over `[guards] delegate_after_seconds`.
    private var delegateAfterOverride: Int?
    private var screenLock: ScreenLockObserver?
    private static let persistTimeout: Duration = .seconds(1)

    /// What startup reads before any infrastructure exists: launch arguments, the store and its first load.
    private struct Startup {
        let settings: LaunchSettings
        let store: TOMLConfigStore
        let initial: ConfigReload
        let theme: Theme
    }

    func showMainWindow() {
        AppFonts.registerBundled()
        let startup = Self.readStartup()
        // Development builds state their state directory so UI tests can check they never use the user's.
        if AppIdentity.current.isDevelopment {
            stateDirectoryForTests = startup.settings.stateDirectory.path(percentEncoded: false)
        }
        do {
            try start(startup)
        } catch {
            fail(error)
        }
    }

    private static func readStartup() -> Startup {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let settings = LaunchSettings(
            arguments: launchArguments(), home: home,
            defaultStateDirectory: AppIdentity.current.defaultStateDirectory(home: home))
        createStateDirectory(settings.stateDirectory)
        let store = TOMLConfigStore(config: settings.configFile, theme: settings.themeFile)
        let initial = ReloadConfig(store: store).execute()
        return Startup(
            settings: settings, store: store, initial: initial,
            theme: ThemeCatalog.apply(initial.config.appearance).theme)
    }

    /// F7.5 review 2: the guard's test flags exist only in Debug, so a persisted default never redirects the daily
    /// build's ⌘K rules or shortens its approvals.
    private static var debugGuardArgumentKeys: [String] {
        #if DEBUG
            LaunchSettings.guardArgumentKeys
        #else
            []
        #endif
    }

    /// F11: the vault's test flags (software key, fixed Touch ID answer, seed, folder) exist only in Debug.
    private static var debugVaultArgumentKeys: [String] {
        #if DEBUG
            LaunchSettings.vaultArgumentKeys
        #else
            []
        #endif
    }

    /// `-Key value` launch arguments land in the argument domain of the user defaults.
    /// Claude Code's `CLAUDE_CONFIG_DIR` rides along in the same map (LaunchSettings keeps three parameters).
    private static func launchArguments() -> [String: String] {
        let keys =
            [
                LaunchSettings.configPathKey, LaunchSettings.shellCommandKey, LaunchSettings.statePathKey,
                LaunchSettings.claudeHomeKey, LaunchSettings.ollamaURLKey, LaunchSettings.userZdotdirKey,
            ] + LaunchSettings.harnessArgumentKeys + LaunchSettings.telemetryArgumentKeys
            + debugGuardArgumentKeys + debugVaultArgumentKeys
        var arguments = keys.reduce(into: [String: String]()) { $0[$1] = UserDefaults.standard.string(forKey: $1) }
        let environment = ProcessInfo.processInfo.environment
        for key in [LaunchSettings.claudeConfigDirKey] + LaunchSettings.harnessEnvironmentKeys {
            arguments[key] = environment[key]
        }
        return arguments
    }

    /// F6: the first 2 MB of an edited file, to find the line of the change ("Editados por Claude").
    nonisolated private static func fileHead(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 2 * 1024 * 1024)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// F6: Neovim sockets under a short owner-only folder (`sun_path` holds 104 bytes).
    private static func editorSocketDirectory(_ settings: LaunchSettings) -> String {
        EditorSocketDirectory.prepare(settings.editorSocketDirectory ?? "/private/tmp/smalti-\(getuid())")
    }

    /// F6: the four harnesses, each reading its own home as `LaunchSettings` resolved it.
    private static func harnessRegistry(_ settings: LaunchSettings) -> HarnessRegistry {
        HarnessRegistry([
            ClaudeHarness(projectsRoot: settings.claudeHome.appending(path: "projects")),
            CodexHarness(home: settings.codexHome),
            AntigravityHarness(root: settings.antigravityRoot),
            OpenCodeHarness(
                database: settings.opencodeDatabase
                    ?? OpenCodeHarness.defaultDatabase(dataHome: settings.opencodeDataHome)),
        ])
    }

    /// F9: only Claude Code and Codex leave transcripts the timeline reads (spec F9: Antigravity and OpenCode wait).
    private static func transcriptSources(_ settings: LaunchSettings) -> TranscriptSources {
        let claude = ClaudeTimeline(projectsRoot: settings.claudeHome.appending(path: "projects"))
        let codex = CodexTimeline(home: settings.codexHome)
        return TranscriptSources(sessions: [claude, codex], projects: [claude, codex])
    }

    /// Owner-only (0700), also when it already existed: it holds scrollback and the IPC socket. A failure is logged;
    /// saving reports it later.
    private static func createStateDirectory(_ directory: URL) {
        let ownerOnly: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: ownerOnly)
            try FileManager.default.setAttributes(ownerOnly, ofItemAtPath: directory.path(percentEncoded: false))
        } catch {
            Logger(subsystem: AppIdentity.current.bundleIdentifier, category: "state")
                .error("could not create the state directory \(directory.path(percentEncoded: false)): \(error)")
        }
    }

    private func start(_ startup: Startup) throws(TerminalEngineError) {
        var terminal = startup.theme.terminal
        terminal.optionAsMeta = startup.initial.config.optionAsMeta
        let runtime = try makeRuntime(
            terminal, configFile: startup.settings.stateDirectory.appending(path: "ghostty.conf"))
        let state = startup.settings.stateDirectory
        welcomeRecord = FileWelcomeRecord(directory: state)
        let engine = GhosttyTerminalEngine(
            runtime: runtime, zshDirectory: state.appending(path: "zsh"),
            userZdotdir: startup.settings.userZdotdir ?? ProcessInfo.processInfo.environment["ZDOTDIR"])
        let archive = FileSessionArchive(directory: state)
        let socket = SocketLocation.socketFile(
            stateDirectory: state, temporaryDirectory: FileManager.default.temporaryDirectory)
        let inputSettings = startup.initial.config.input
        let inputSocket =
            inputSettings.isEnabled
            ? SocketLocation.socketFile(
                named: "input", stateDirectory: state, temporaryDirectory: FileManager.default.temporaryDirectory)
            : nil
        let endpoints = Self.ipcEndpoints(socket: socket, inputSocket: inputSocket)
        let environment = PaneEnvironment(
            version: Self.version,
            extra: [
                "SMALTI_GHOST_COLOR": startup.theme.text.ghostText.hexString,
                // F7.7: the CLI a pane's agent runs (hooks, guards) answers in the app's language.
                "SMALTI_LANGUAGE": InterfaceLanguage.current.rawValue,
            ],
            files: PaneFileLocator(stateDirectory: state),
            ipc: endpoints, telemetry: startTelemetry(startup))
        harnesses = Self.harnessRegistry(startup.settings)
        timelineSources = Self.transcriptSources(startup.settings)
        layoutSharing = LayoutSharing(
            layouts: archive, files: SharedLayoutFiles(), harnesses: harnesses,
            home: FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false))
        projects = ProjectsCoordinator(
            files: FileProjectFiles(), records: FileProjectRecords(directory: state), harnesses: harnesses,
            // Final review: a linked home is compared as the real paths the discovery climbs.
            home: FileProjectFiles().realPath(
                FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)),
            windows: { [weak self] in self?.compositions ?? [] })
        let captures = HarnessCaptures(registry: harnesses)
        self.captures = captures
        // F6: `-SmaltiNvimConfigHome` in tests, never the user's `~/.config/nvim`.
        let claudecode = ClaudecodeNvimInstaller(configHome: startup.settings.nvimConfigHome)
        let editor = EditorSettings(
            editedFiles: TrackEditedFiles(readFile: Self.fileHead), nvim: startup.settings.nvimCommand,
            socketDirectory: Self.editorSocketDirectory(startup.settings), bridge: NeovimBridge(),
            connectsEditor: { claudecode.isInstalled })
        connectsEditor = editor.connectsEditor
        let dependencies = TilingController.Dependencies(
            engine: engine, configStore: startup.store, paneEnvironment: environment, transcripts: archive,
            namedLayouts: archive,
            harnesses: harnesses, captures: captures, editor: editor, updates: updates,
            agents: guardedAgents(
                Self.agentDependencies(notifier: makeNotifier(), claudecode: claudecode), startup: startup),
            home: try homeDirectory(),
            shellOverride: startup.settings.shellOverride,
            // A reload keeps the steps taken with ⌘+ and ⌘− on top of the new `font_size`.
            applyAppearance: { [weak self, weak runtime, weak engine] appearance throws(TerminalEngineError) in
                guard let self else { return }
                engine?.gridPadding = Point(x: appearance.paddingX, y: appearance.paddingY)
                fontScale = fontScale.rebased(appearance.fontSize)
                try runtime?.apply(appearance.withFontSize(fontScale.size))
            })
        fontScale = FontScale(base: startup.theme.terminal.fontSize)
        engine.gridPadding = Point(x: startup.theme.terminal.paddingX, y: startup.theme.terminal.paddingY)
        engine.reportsPointerWords = startup.initial.config.preview.hover
        controllerDependencies = dependencies
        configStore = startup.store
        configFile = startup.settings.configFile
        restorePreferences = archive
        startAppearance(startup)
        let (controller, visibility) = makeController(dependencies, initial: startup.initial)
        startReviews(startup, engine: engine, cli: endpoints?.cli)
        listenForAgents(on: socket, controller: controller)
        startVault(startup, cli: endpoints?.cli)
        if let inputSocket { startInput(on: inputSocket, settings: inputSettings, startup: startup, engine: engine) }
        startObservatory(startup, controller: controller)
        var save = SaveSession(archive: archive, transcripts: archive, scrollback: engine)
        save.mask = { [secretMasker] in secretMasker.masked($0) }
        let keeper = SessionKeeper(save: save)
        // The window in front at the time reports it: the first one may be closed by then.
        keeper.onFailure = { [weak self] reason in self?.controller?.report(.sessionSaveFailed(reason)) }
        keeper.editorPositions = { [weak self] in await self?.editorPositions() ?? [:] }
        self.runtime = runtime
        self.engine = engine
        sessionKeeper = keeper
        let composition = makeComposition(controller, visibility: visibility, engine: engine)
        installMenus(engine)
        // The receiver started before any window existed: its first status reaches the bar now.
        if let claudeTelemetry { telemetryChanged(claudeTelemetry) }
        let choice = LoadLastSession(archive: archive, preferences: archive).execute()
        switch choice {
        case .startFresh:
            controller.start()
        case .startFreshAfterUnreadable(let reason):
            controller.start()
            controller.report(.unreadableSession(reason))
        case .startFreshKeepingNewer(let version):
            controller.start()
            controller.report(.newerSession(version))
        case .restoreAll(let snapshot):
            let plans = WindowRestorePlan.make(from: snapshot, mode: .full, selection: .defaults(for: snapshot))
            restoreWindows(snapshot, plans: plans, into: composition)
        case .ask(let snapshot):
            // Asked where the first window was, so restoring does not move it under the user's eyes.
            if let frame = snapshot.windows.first?.frame { composition.place(at: frame) }
            composition.ask(snapshot, preferences: archive)
        }
        // While the resume screen asks, nothing is saved: quitting there keeps the last session.
        if !composition.isAskingToRestore { beginSaving(keepingPreviousSession: false) }
        let isFresh = if case .startFresh = choice { true } else { false }
        offerWelcome(in: composition, hasSavedSession: !isFresh)
    }

    // MARK: - Welcome (F7.7)

    /// The card opens only on a fresh install; someone who already used Smalti (a saved session) is marked as done.
    private func offerWelcome(in composition: WindowComposition, hasSavedSession: Bool) {
        guard let welcomeRecord else { return }
        let show = ShowWelcome(record: welcomeRecord)
        Task { [weak self, weak composition] in
            guard await show.shouldShowAtLaunch(hasSavedSession: hasSavedSession), let self, let composition else {
                return
            }
            composition.showWelcome(actions: welcomeActions(for: composition, marking: welcomeRecord))
        }
    }

    /// Opened from ⌘K or the help: one card for the app (the window that has it comes forward), and closing it
    /// marks nothing (spec F7.7).
    private func showWelcomeByHand(in composition: WindowComposition) {
        if let open = compositions.first(where: \.hasWelcomeOpen) {
            open.window.makeKeyAndOrderFront(nil)
            return
        }
        composition.showWelcome(actions: welcomeActions(for: composition, marking: nil))
    }

    /// `record` is where finishing or skipping marks the card seen; nil when it was opened by hand.
    private func welcomeActions(for composition: WindowComposition, marking record: FileWelcomeRecord?)
        -> WelcomeActions
    {
        WelcomeActions(
            states: { [weak composition] in composition?.controller.catalogState().integrations ?? [:] },
            install: { [weak composition] id, done in composition?.controller.installIntegration(id, then: done) },
            selectTheme: { [weak self] theme in self?.appearance?.selectTheme(theme) },
            markDone: {
                guard let record else { return }
                Task {
                    do {
                        try await record.markDone()
                    } catch {
                        Logger(subsystem: AppIdentity.current.bundleIdentifier, category: "state")
                            .error("could not mark the welcome card as seen: \(String(describing: error))")
                    }
                }
            })
    }

    // MARK: - Appearance (F5)

    private func startAppearance(_ startup: Startup) {
        let session = AppearanceSession(
            config: startup.initial.config, themeFile: startup.settings.themeFile
        ) { [weak self] error in self?.controller?.report(.invalidConfig(error)) }
        session.onApply = { [weak self] document in self?.applyAppearance(document) }
        session.onRefresh = { [weak self] in self?.compositions.forEach { $0.refreshAppearancePanel() } }
        appearance = session
    }

    /// Every window paints the document; the engine (the app's) takes its terminal appearance once.
    private func applyAppearance(_ document: AppearanceDocument) {
        compositions.forEach { $0.controller.adopt(document) }
        compositions.first?.controller.applyEngineAppearance()
        input?.sendPromptStyle()
    }

    // MARK: - Windows (F4.5)

    /// A controller whose agents count as seen only while its own window is the key one, on screen.
    private func makeController(_ dependencies: TilingController.Dependencies, initial: ConfigReload)
        -> (TilingController, WindowVisibility)
    {
        let visibility = WindowVisibility()
        var agents = TilingController.AgentDependencies(
            notifier: dependencies.agents.notifier, integrations: dependencies.agents.integrations,
            isAppActive: { [weak visibility] in visibility?.isSeen ?? false })
        agents.guards = dependencies.agents.guards
        agents.vaultCatalog = dependencies.agents.vaultCatalog
        let controller = TilingController(dependencies.with(agents: agents), initial: initial)
        controller.promptHeader = { [weak self] pane in self?.promptHeader?(pane) }
        return (controller, visibility)
    }

    /// A window for `controller`, cascaded from the front one, in front. Its controller has not opened panes yet.
    @discardableResult
    private func makeComposition(
        _ controller: TilingController, visibility: WindowVisibility, engine: GhosttyTerminalEngine
    ) -> WindowComposition {
        let window = SmaltiWindow(theme: controller.theme)
        visibility.window = window
        if let front, let visible = (front.window.screen ?? NSScreen.main)?.visibleFrame {
            let next = WindowFrame.cascaded(
                from: front.windowedFrame, size: Size(width: window.frame.width, height: window.frame.height),
                visible: Rect(visible))
            window.setFrame(NSRect(next), display: false)
        }
        window.makeKeyAndOrderFront(nil)
        if let path = stateDirectoryForTests { window.setAccessibilityValue(path) }
        let composition = WindowComposition(window: window, controller: controller, services: windowServices(engine))
        controller.projectCatalog = { [weak self, weak composition] in
            guard let self, let composition else { return nil }
            return projects?.catalog(for: composition)
        }
        compositions.append(composition)
        frontID = composition.id
        window.contentView?.layoutSubtreeIfNeeded()
        composition.controller.showSecureInput(secureInput.entry.isRequested)
        return composition
    }

    /// A new window with a fresh controller; nil before the engine exists.
    private func makeWindow() -> WindowComposition? {
        guard let dependencies = controllerDependencies, let store = configStore, let engine else { return nil }
        let (controller, visibility) = makeController(dependencies, initial: ReloadConfig(store: store).execute())
        // Block 4 review (M2): painted with the panel's document, also before theme.toml has it.
        if let document = appearance?.document { controller.adopt(document) }
        return makeComposition(controller, visibility: visibility, engine: engine)
    }

    /// Every window as the session sees it, the front one marked; nil with no windows.
    private func windowSet() -> WindowSet? {
        guard let first = compositions.first else { return nil }
        let set = compositions.dropFirst().reduce(WindowSet(first: first.state)) { $0.opening($1.state) }
        return set.bringingToFront(front?.id ?? first.id)
    }

    private func windowsChanged() {
        mainMenu?.refresh()
        guard let set = windowSet() else { return }
        sessionKeeper?.changed(set)
        let panes = Set(set.allPanes.map(\.id))
        input?.keepOnly(panes)
        // A closed pane's agent no longer waits for anyone (final review, M1); unchanged prompts send nothing.
        for composition in compositions {
            composition.controller.set.workspaces.forEach { input?.agentsChanged(in: $0.id) }
        }
        if secureInput.entry.isRequested {
            secureInput.keep(panes: panes)
            compositions.forEach { $0.controller.showSecureInput(secureInput.entry.isRequested) }
        }
    }

    private func composition(containing pane: PaneID) -> WindowComposition? {
        compositions.first { $0.controller.set.workspace(containing: pane) != nil }
    }

    private func perform(_ command: CommandID, from composition: WindowComposition) {
        switch command {
        case .windowNew: openWindow(from: composition)
        case .windowClose: closeWindow(composition)
        case .windowFullscreen: composition.window.toggleFullScreen(nil)
        case .windowMinimize: composition.window.miniaturize(nil)
        case .agentJump: jumpToWaitingAgent(from: composition)
        case .configReload:
            // The engine's appearance is the app's: one window applies it, the others follow the file.
            let isReloaded = compositions.first?.controller.reloadConfig() ?? false
            compositions.dropFirst().forEach { $0.controller.rereadConfig() }
            // Block 4 review (C1): only a reload that loaded replaces the panel's document.
            if isReloaded, let config = compositions.first?.controller.config {
                appearance?.reload(config)
                engine?.reportsPointerWords = config.preview.hover
                claudeTelemetry?.apply(config.extras)
                approvals?.settings = guardSettings(config.guards)
                scheduleApprovalExpiry()
                reviews?.settings = config.review
                vault?.session.update(config.vault)
                // Review 2: turning the review off leaves an open one waiting for its decision; say so.
                if !config.review.isEnabled, reviews?.allPending.isEmpty == false {
                    composition.controller.report(ReviewTexts.current.stillOpenAfterDisable)
                }
                input?.sendPromptStyle()
            }
            mainMenu?.refresh()
        case .appAbout: showAbout()
        case .updatesCheck: updates.map { CheckForUpdates(updates: $0).execute() }
        case .updatesAutomatic:
            guard let updates else { return }
            composition.controller.report(
                StatusMessage(
                    text: SetAutomaticUpdates(updates: updates, texts: .current).toggle(), isTransient: true))
            mainMenu?.refresh()
        case .helpDocs: URLOpener.open(SmaltiLinks.documentation(for: .current))
        case .appSupport: URLOpener.open(SmaltiLinks.support(for: .current))
        case .helpPrivacy: URLOpener.open(SmaltiLinks.privacy(for: .current))
        case .helpWelcome: showWelcomeByHand(in: composition)
        case .feedbackReport:
            composition.showFeedback(summary: Self.buildInfo.summary) { [weak self] kind, includesLogs in
                self?.report(kind, includingLogs: includesLogs)
            }
        case .logsShow: Task { await saveLogs() }
        case .fontIncrease: scaleFont(fontScale.increased())
        case .fontDecrease: scaleFont(fontScale.decreased())
        case .fontReset: scaleFont(fontScale.reset())
        case .configOpen: openConfig()
        case .appearanceOpen: appearance.map(composition.toggleAppearance)
        case .themeOpen: appearance?.openThemeFile()
        case .themeNext:
            let next = composition.controller.config.appearance.theme.next
            appearance?.selectTheme(next)
        case .ansiReset: appearance?.edit { $0.resetANSI() }
        case .legibilityToggle: appearance?.edit { $0.appearance.protectLegibility.toggle() }
        case .promptStudio: appearance.map(composition.toggleStudio)
        case .promptApply: composition.performInStudio(.apply)
        case .promptExport: composition.performInStudio(.export)
        case .secureInputToggle:
            secureInput.toggle()
            showSecureInput()
        case .layoutImport:
            layoutSharing?.importLayout(in: composition.window) { [weak composition] in
                composition?.controller.report($0)
            }
        case .projectRecent: projects?.showRecents(in: composition)
        case .projectSave: projects?.save(from: composition)
        default:
            if let root = command.projectRoot {
                projects?.open(root, from: composition)
                return
            }
            if case .export(let name)? = command.namedLayout {
                layoutSharing?.export(name, from: composition.window) { [weak composition] in
                    composition?.controller.report($0)
                }
            }
        }
    }

    /// ⌘N: a window with one pane in the directory a new pane of `origin` would open in.
    private func openWindow(from origin: WindowComposition?) {
        let directory = origin?.controller.set.active.directoryForNewPane ?? controller?.home
        guard let directory, let window = makeWindow() else { return }
        window.controller.start(in: directory)
    }

    /// ⇧⌘W: closes the window and its panes, after asking if something runs in it; the last window quits instead
    /// (which asks about the whole app and saves it).
    private func closeWindow(_ composition: WindowComposition) {
        guard compositions.count > 1 else {
            NSApp.terminate(nil)
            return
        }
        guard let engine else { return }
        let busy = RunningPrograms(engine: engine, texts: .current).busy(
            in: composition.controller.set.workspaces.flatMap(\.panes))
        guard
            let question = CloseGuard.question(
                for: .window, busy: busy, settings: composition.controller.config.window, texts: .current)
        else {
            close(composition)
            return
        }
        CloseConfirmation.ask(question, in: composition.window) { [weak self, weak composition] confirmed in
            guard confirmed, let composition else { return }
            self?.close(composition)
        }
    }

    private func close(_ composition: WindowComposition) {
        guard var set = windowSet(), let engine else { return }
        guard CloseWindow(engine: engine).execute(composition.id, in: &set) == .closed else {
            NSApp.terminate(nil)
            return
        }
        compositions.removeAll { $0 === composition }
        composition.controller.forgetAllPanes()
        retainApprovals()
        composition.closeOverlays()
        // Block 4 review (I2): its Esc monitor and the color panel's target go with the window.
        composition.closeAppearancePanel()
        composition.closeStudio()
        composition.window.close()
        observatoryOpenChanged()
        frontID = set.frontID
        front?.window.makeKeyAndOrderFront(nil)
        windowsChanged()
    }

    /// ⌘J: the agent that has waited longest, in whichever window; that window comes to the front.
    private func jumpToWaitingAgent(from origin: WindowComposition) {
        guard let windows = windowSet(), let pane = AttentionQueue.panes(in: windows).first,
            let owner = composition(containing: pane), owner.controller.activate(pane)
        else {
            origin.controller.reportNobodyWaiting()
            return
        }
        owner.window.makeKeyAndOrderFront(nil)
    }

    /// Rebuilds the saved windows that have something chosen (`WindowRestorePlan`): the first into `first`, the
    /// rest into new ones, each at its saved frame refitted to the screens there are now. With nothing chosen,
    /// `first` starts fresh.
    private func restoreWindows(
        _ snapshot: SessionSnapshot, plans: [WindowRestorePlan], into first: WindowComposition
    ) {
        guard !plans.isEmpty else {
            first.controller.start()
            return
        }
        var inFront: WindowComposition?
        for (index, window) in plans.enumerated() {
            guard let composition = index == 0 ? first : makeWindow() else { continue }
            if let frame = window.saved.frame { composition.place(at: frame) }
            composition.controller.restore(window.plan, savedAt: snapshot.savedAt)
            if window.saved.isFullScreen { composition.window.toggleFullScreen(nil) }
            if window.isFront { inFront = composition }
        }
        inFront?.window.makeKeyAndOrderFront(nil)
    }

    /// What the user chose on "Retomar donde quedaste", in the window that asked.
    private func restoreChosen(_ choice: RestoreChoice, snapshot: SessionSnapshot, in asking: WindowComposition) {
        switch choice {
        case .restore(let selection):
            let plans = WindowRestorePlan.make(from: snapshot, mode: .full, selection: selection)
            restoreWindows(snapshot, plans: plans, into: asking)
        case .layoutsOnly:
            let plans = WindowRestorePlan.make(from: snapshot, mode: .layoutsOnly, selection: .defaults(for: snapshot))
            restoreWindows(snapshot, plans: plans, into: asking)
        case .startClean:
            asking.controller.start()
            beginSaving(keepingPreviousSession: true)
            return
        case .restoreAndOpen(let selection, let plan, let directory):
            // Nothing checked: the opened session is the first pane, with no empty shell next to it.
            if selection.checkedCount(in: snapshot) == 0 {
                if case .open = plan {
                    asking.controller.openHarnessSession(plan, directory: directory)
                    beginSaving(keepingPreviousSession: false)
                    return
                }
                asking.controller.start()
            } else {
                restoreWindows(
                    snapshot, plans: WindowRestorePlan.make(from: snapshot, mode: .full, selection: selection),
                    into: asking)
            }
            asking.controller.openHarnessSession(plan, directory: directory)
        }
        beginSaving(keepingPreviousSession: false)
    }

    // MARK: - Menus and app commands (F4.5)

    private func installMenus(_ engine: GhosttyTerminalEngine) {
        let menu = MainMenu(
            model: { [weak self] in self?.menuBar() ?? .empty },
            perform: { [weak self] command in self?.performFromMenu(command) })
        menu.install()
        mainMenu = menu
        engine.contextMenu = { [weak self] pane in self?.contextMenu(for: pane) }
        // F6: ⌘-click on a text file opens it in the window's Neovim.
        engine.commandClick = { [weak self] pane, word in
            guard let owner = self?.compositions.first(where: { $0.controller.pane(byID: pane) != nil }) else {
                return false
            }
            return owner.controller.editors.commandClick(on: word, in: pane)
        }
        // UI tests read the cell size to see ⌘+ and ⌘− take effect (F4.5 C9).
        engine.exposesCellSize = UserDefaults.standard.bool(forKey: "SmaltiExposeCellSize")
    }

    private func menuBar() -> MenuBar {
        guard let controller else { return .empty }
        var state = CatalogState(workspaces: controller.set, savedLayouts: controller.savedLayouts())
        state.updates = UpdatesAvailability(updates)
        // F8.5 review 2: "Guardar layout del proyecto" is enabled only with a pane to save, as ⌘K offers it.
        if let front, let projects, projects.canSave(in: front) {
            // The menu shows no subtitle: the folder only enables the item.
            state.projects = CatalogProjects(listings: [], home: "", saveRoot: "")
        }
        let commands = CommandCatalog.commands(
            for: state, keymap: controller.config.keys, layouts: .standard, texts: .current)
        // The item shows the user's own choice; a password prompt turning it on is shown by the status bar.
        let checked: Set<CommandID> = secureInput.entry.isOnByUser ? [.secureInputToggle] : []
        return MenuModel.bar(
            keymap: controller.config.keys, commands: commands,
            state: MenuState(
                workspaces: controller.set, checked: checked, context: front?.menuContext ?? .unrestricted),
            texts: .current)
    }

    /// A menu item acts on the window in front; with none (all closed while quitting), only ⌘N makes sense.
    private func performFromMenu(_ command: CommandID) {
        // Another window is key ("Acerca de"): copy, paste, select all and close are its own.
        if let key = NSApp.keyWindow, !(key is SmaltiWindow), let standard = Self.standardActions[command] {
            NSApp.sendAction(standard, to: nil, from: nil)
            return
        }
        guard let front else {
            if command == .windowNew { openWindow(from: nil) }
            return
        }
        front.controller.perform(command)
    }

    private static let standardActions: [CommandID: Selector] = [
        .terminalCopy: #selector(NSText.copy(_:)), .terminalPaste: #selector(NSText.paste(_:)),
        .terminalSelectAll: #selector(NSResponder.selectAll(_:)), .paneClose: #selector(NSWindow.performClose(_:)),
        .windowClose: #selector(NSWindow.performClose(_:)),
    ]

    /// Right click on a pane: its window comes forward, the pane takes the focus, then the item runs.
    private func contextMenu(for pane: PaneID) -> NSMenu? {
        guard let owner = composition(containing: pane) else { return nil }
        let menu = NSMenu()
        let keymap = owner.controller.config.keys
        for item in MenuModel.contextMenu(keymap: keymap, texts: .current) {
            guard !item.isSeparator, let command = item.command else {
                menu.addItem(.separator())
                continue
            }
            let shortcut = item.chord.flatMap(KeyEquivalent.init)
            let nsItem = ClosureMenuItem(title: item.title, keyEquivalent: shortcut?.key ?? "") { [weak owner] in
                owner?.controller.focus(pane)
                owner?.controller.perform(command)
            }
            nsItem.keyEquivalentModifierMask = shortcut?.modifiers ?? []
            nsItem.allowsAutomaticKeyEquivalentLocalization = false
            menu.addItem(nsItem)
        }
        return menu
    }

    /// Every terminal at the new size; panes opened later get it too (the engine's config carries it).
    private func scaleFont(_ scale: FontScale) {
        guard scale != fontScale, let appearance = controller?.theme.terminal else { return }
        do {
            try runtime?.apply(appearance.withFontSize(scale.size))
            // Only a size that took effect becomes the one the next step starts from.
            fontScale = scale
        } catch {
            controller?.report(.engineFailure(error))
        }
    }

    /// A password prompt started or ended in `pane`: secure entry follows, and every status bar says so.
    private func secureInputRequested(_ isOn: Bool, in pane: PaneID) {
        secureInput.prompt(in: pane, isAsking: isOn)
        showSecureInput()
    }

    private func showSecureInput() {
        compositions.forEach { $0.controller.showSecureInput(secureInput.entry.isRequested) }
        mainMenu?.refresh()
    }

    // MARK: - Feedback and logs (F4.5)

    /// What a report says about this build and this Mac.
    private static var buildInfo: BuildInfo {
        let commit = Bundle.main.infoDictionary?["SmaltiGitCommit"] as? String ?? "?"
        let system = ProcessInfo.processInfo.operatingSystemVersion
        return BuildInfo(
            version: version, commit: commit, macOS: "\(system.majorVersion).\(system.minorVersion)", chip: chipName)
    }

    /// "Apple M4", from the kernel; "Apple silicon" when it cannot be read.
    private static var chipName: String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        guard size > 0 else { return "Apple silicon" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 else { return "Apple silicon" }
        return String(decoding: bytes.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self)
    }

    /// Saves the logs first when asked, then opens the prefilled issue: the user reads it and submits it.
    private func report(_ kind: FeedbackKind, includingLogs: Bool) {
        Task {
            if includingLogs { await saveLogs() }
            URLOpener.open(FeedbackReport.issueURL(kind: kind, build: Self.buildInfo, texts: .current))
        }
    }

    /// "Mostrar registros…": this run's logs in Downloads (`-SmaltiDownloadsPath` in tests), shown in Finder.
    private func saveLogs() async {
        let stamp = Date.now.formatted(
            .verbatim(
                "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
                timeZone: .current, calendar: .current))
        let file = Self.downloads.appending(path: "smalti-registros-\(stamp).log")
        do {
            try await diagnostics.export(to: file, heading: Self.buildInfo.summary)
            URLOpener.reveal(file)
        } catch {
            logger.error("could not save the logs: \(String(describing: error), privacy: .public)")
            controller?.report(.logsFailed(file.path(percentEncoded: false)))
        }
    }

    private static var downloads: URL {
        if let path = UserDefaults.standard.string(forKey: "SmaltiDownloadsPath"), !path.isEmpty {
            return URL(filePath: path)
        }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Downloads")
    }

    /// "Acerca de Smalti": the standard panel with the version, the commit, the credits and (F7.6) the links to the
    /// documentation, to support Smalti and to the third-party notices inside the bundle.
    private func showAbout() {
        let build = Self.buildInfo
        let ghostty = Bundle.main.infoDictionary?["SmaltiGhosttyVersion"] as? String ?? "?"
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationVersion: "\(build.version) (\(build.commit))", .version: "",
            .credits: AboutCredits.text(ghosttyVersion: ghostty, notices: Self.noticesFile),
        ])
        NSApp.activate()
    }

    private static var noticesFile: URL? {
        Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md")
    }

    /// F7.6: Release builds read `SUFeedURL`; Debug ones have none and update only in UI tests, with a local feed.
    /// An updater that does not start counts as none (review 2, M3): ⌘K never offers a check that would do nothing.
    private static func makeUpdates() -> SparkleUpdates? {
        #if DEBUG
            let override = UserDefaults.standard.string(forKey: updateFeedKey).flatMap(URL.init(string:))
        #else
            let override: URL? = nil
        #endif
        guard let updates = SparkleUpdates.make(bundle: .main, feedOverride: override) else { return nil }
        do {
            try updates.start()
            return updates
        } catch {
            Logger(subsystem: AppIdentity.current.bundleIdentifier, category: "updates")
                .error("the updater did not start: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// `-SmaltiUpdateFeedURL <url>` (Debug, UI tests): the feed Smalti Dev checks.
    static let updateFeedKey = "SmaltiUpdateFeedURL"

    /// ⌘,: the TOML in the user's editor; written first from the commented template when there is none.
    private func openConfig() {
        guard let file = configFile else { return }
        let path = file.path(percentEncoded: false)
        if !FileManager.default.fileExists(atPath: path) {
            do {
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try ConfigTemplate.text(defaults: .defaults, texts: ConfigTexts.current.template).write(
                    to: file, atomically: true, encoding: .utf8)
            } catch {
                logger.error("could not write the config template: \(String(describing: error), privacy: .public)")
                controller?.report(.configTemplateFailed(path))
                return
            }
        }
        URLOpener.open(file)
    }

    /// The Dock's menu: "Nueva ventana".
    func dockMenu() -> NSMenu {
        let menu = NSMenu()
        for item in MenuModel.dockMenu(texts: .current) {
            menu.addItem(
                ClosureMenuItem(title: item.title) { [weak self] in self?.openWindow(from: self?.front) })
        }
        return menu
    }

    private func windowServices(_ engine: GhosttyTerminalEngine) -> WindowServices {
        WindowServices(
            engine: engine, harnesses: harnesses,
            makeSessionSearch: { [harnesses, connectsEditor] in
                SessionSearchModel(registry: harnesses, connectsEditor: connectsEditor)
            },
            changed: { [weak self] in self?.windowsChanged() },
            restoreChosen: { [weak self] choice, snapshot, asking in
                self?.restoreChosen(choice, snapshot: snapshot, in: asking)
            },
            appCommand: { [weak self] command, composition in self?.perform(command, from: composition) },
            becameFront: { [weak self] composition in
                self?.frontID = composition.id
                self?.mainMenu?.refresh()
            },
            completionMenu: { [weak self] in self?.completionMenu },
            historyPalette: { [weak self] in self?.historyPalette },
            openHistory: { [weak self] pane in self?.input?.openHistory(for: pane) },
            observatoryOpenChanged: { [weak self] in self?.observatoryOpenChanged() },
            secureInputRequested: { [weak self] isOn, pane in self?.secureInputRequested(isOn, in: pane) },
            imageFiles: ImageIOImageFiles(),
            lastCommand: { [weak self] pane in await self?.input?.lastCommand(in: pane) },
            processes: processesServices(engine),
            timeline: timelineServices(), vault: vaultServices())
    }

    /// F11: one set of vault use cases for every window; each window's panel follows its own focused pane.
    private func vaultServices() -> VaultWindowServices {
        VaultWindowServices(
            make: { [weak self] in self?.vaultPanel },
            target: { [weak self] workspace in self?.vaultTarget(workspace) },
            close: { [weak self] in self?.vault?.close() },
            migration: { [weak self] in self?.vaultMigration })
    }

    /// F9: each window gets its own timeline use cases; they read only while its timeline is open.
    private func timelineServices() -> TimelineServices {
        let sources = timelineSources
        let policy = MaskedText { [secretMasker] in secretMasker.masker }
        return TimelineServices(
            make: {
                TimelineController.Dependencies(
                    show: ShowTimeline(sources: sources),
                    copy: CopyTimelineItem(sources: sources, policy: policy, texts: .current),
                    search: SearchTranscripts(sources: sources, policy: policy), policy: policy)
            },
            readable: sources.readable,
            projectRoot: { [weak self] workspace, directory in
                self?.projects?.root(of: workspace, focusedDirectory: directory) ?? directory
            },
            livePanes: { [weak self] in
                guard let set = self?.windowSet() else { return [:] }
                let names = PaneNames.of(set, texts: .current)
                return Dictionary(
                    set.allPanes.compactMap { pane in
                        (pane.agent?.sessionID ?? pane.harnessBinding?.sessionID).flatMap { id in
                            names[pane.id].map { (id, $0) }
                        }
                    }, uniquingKeysWith: { first, _ in first })
            },
            liveStates: { [weak self] in
                guard let panes = self?.windowSet()?.allPanes else { return [:] }
                return Dictionary(
                    panes.compactMap { pane in pane.agent.map { ($0.sessionID, $0.state.kind) } },
                    uniquingKeysWith: { first, _ in first })
            },
            paneNames: { [weak self] in self?.windowSet().map { PaneNames.of($0, texts: .current) } ?? [:] })
    }

    /// F8: the processes and ports views read and act through these adapters only while a view is open; each window
    /// gets its own use cases (its own previous sample and stop requests).
    private func processesServices(_ engine: GhosttyTerminalEngine) -> ProcessesServices {
        let running = DarwinRunningProcesses()
        let ports = DarwinListeningPorts()
        let control = DarwinProcessControl()
        let grace = Self.stopGrace
        let policy = StopPolicy(ownPID: ProcessInfo.processInfo.processIdentifier)
        return ProcessesServices(
            make: {
                ProcessesController.Dependencies(
                    refresher: ProcessesRefresher(
                        observe: ObserveProcesses(processes: running, ports: ports), timing: .standard),
                    stop: StopProcess(control: control, grace: Self.nanoseconds(grace)),
                    lower: LowerPriority(control: control), policy: policy, home: NSHomeDirectory())
            },
            grace: grace,
            paneNames: { [weak self] in self?.windowSet().map { PaneNames.of($0, texts: .current) } ?? [:] },
            foregroundGroups: { [weak self] in
                let panes = self?.windowSet()?.allPanes ?? []
                return Dictionary(
                    panes.compactMap { pane in engine.foregroundGroup(of: pane.id).map { (pane.id, $0) } }
                ) { first, _ in first }
            },
            showPane: { [weak self] pane in
                guard let owner = self?.composition(containing: pane), owner.controller.activate(pane) else {
                    return false
                }
                owner.window.makeKeyAndOrderFront(nil)
                return true
            })
    }

    /// F8: how long a process has to quit after "Stop" before forcing is offered; `-SmaltiStopGraceSeconds` shortens
    /// it in UI tests (Debug only).
    private static var stopGrace: Duration {
        #if DEBUG
            let override = UserDefaults.standard.double(forKey: "SmaltiStopGraceSeconds")
            if override > 0 { return .milliseconds(Int(override * 1000)) }
        #endif
        return .seconds(3)
    }

    private static func nanoseconds(_ duration: Duration) -> UInt64 {
        let parts = duration.components
        return UInt64(max(parts.seconds, 0)) * 1_000_000_000 + UInt64(max(parts.attoseconds, 0) / 1_000_000_000)
    }

    /// A second instance of this build (its socket was taken) never saves: it would overwrite the first one's
    /// session and prune its scrollback.
    private func beginSaving(keepingPreviousSession: Bool) {
        guard telemetry != nil, let keeper = sessionKeeper, let set = windowSet() else { return }
        keepingPreviousSession ? keeper.startKeepingPreviousSession(with: set) : keeper.start(with: set)
    }

    /// macOS notifications; `-SmaltiNotificationLog <file>` writes them to a file instead (UI tests). A click shows the
    /// pane: the closures reach the controller once it exists.
    private func makeNotifier() -> any Notifier {
        if let log = UserDefaults.standard.string(forKey: "SmaltiNotificationLog"), !log.isEmpty {
            return FileLogNotifier(file: URL(filePath: log))
        }
        return UserNotificationsNotifier(
            onActivate: { [weak self] pane in
                NSApp.activate()
                guard let front = self?.composition(containing: pane) ?? self?.front else { return }
                if front.window.isMiniaturized { front.window.deminiaturize(nil) }
                front.window.makeKeyAndOrderFront(nil)
                front.dismissObservatory()
                front.controller.activate(pane)
            },
            onDenied: { [weak self] in self?.controller?.report(.notificationsDisabled) })
    }

    /// The observatory's sources: Claude's transcripts and session registry, Ollama and the machine (F3).
    private func startObservatory(_ startup: Startup, controller: TilingController) {
        let settings = startup.settings
        // A second instance of this build (its socket was taken) never writes the first one's state.
        let indexFile =
            telemetry == nil
            ? FileManager.default.temporaryDirectory.appending(path: "smalti-observatory-\(UUID().uuidString).json")
            : settings.stateDirectory.appending(path: "observatory/index.json")
        let transcripts = ClaudeTranscripts(claudeHome: settings.claudeHome, indexFile: indexFile, now: { .now })
        self.transcripts = transcripts
        // F11 (review 2): the index on disk keeps tool summaries masked too, not only the screen.
        Task { [secretMasker] in await transcripts.masking { secretMasker.masked($0) } }
        let sources = ObservatorySources(
            transcripts: MaskedTranscripts(transcripts, mask: { [secretMasker] in secretMasker.masked($0) }),
            live: ClaudeSessionRegistry(claudeHome: settings.claudeHome),
            localModels: OllamaLocalModels(baseURL: settings.ollamaURL), system: DarwinSystemMetrics(),
            catalog: startup.initial.config.observatory.catalog,
            home: FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false),
            usage: [
                OpenCodeUsage(
                    database: settings.opencodeDatabase
                        ?? OpenCodeHarness.defaultDatabase(dataHome: settings.opencodeDataHome))
            ])
        let refresher = ObservatoryRefresher(
            observe: ObserveAgents(sources),
            callbacks: .init(
                panes: { [weak self] in self?.compositions.flatMap { PaneAgent.all(in: $0.controller.set) } ?? [] },
                onSnapshot: { [weak self] frame in self?.compositions.forEach { $0.show(frame) } },
                onError: { [weak self] in self?.controller?.report(.transcriptsUnreadable($0)) },
                telemetry: { [weak self] in
                    (self?.claudeTelemetry?.ledger ?? TelemetryLedger(), self?.claudeTelemetry?.status ?? .off)
                }))
        refresher.start()
        observatory = refresher
    }

    // MARK: - Telemetry (F7)

    /// Starts the receiver before the first pane opens, so every pane gets the variables from the start.
    private func startTelemetry(_ startup: Startup) -> CollectTelemetry {
        let settings = startup.settings
        let collector = CollectTelemetry(
            receiver: LoopbackOTLPReceiver(),
            settings: ClaudeSettingsTelemetryCheck(
                claudeHome: settings.claudeHome,
                managedSettings: settings.managedSettings ?? ClaudeSettingsTelemetryCheck.defaultManagedSettings))
        collector.onChange = { [weak self, weak collector] in
            guard let self, let collector else { return }
            telemetryChanged(collector)
        }
        collector.apply(startup.initial.config.extras)
        claudeTelemetry = collector
        telemetryProbe = settings.telemetryProbe
        return collector
    }

    private var telemetryProbe: URL?

    private func telemetryChanged(_ collector: CollectTelemetry) {
        observatory?.telemetryChanged()
        writeTelemetryProbe(collector.status)
        guard case .failed(let error) = collector.status else {
            reportedTelemetryFailure = nil
            return
        }
        let reason = error.message(.current)
        // Once per failure: a later reload that fails the same way does not repeat it.
        guard reportedTelemetryFailure != reason, let controller else { return }
        reportedTelemetryFailure = reason
        controller.report(.telemetryReceiverFailed(reason))
    }

    /// `-SmaltiTelemetryProbe <file>` (tests): the receiver's status and port, rewritten on every change.
    private func writeTelemetryProbe(_ status: TelemetryStatus) {
        guard let telemetryProbe else { return }
        let fields: [String: Any] =
            switch status {
            case .off: ["status": "off"]
            case .configuredByUser: ["status": "configuredByUser"]
            case .listening(let endpoint): ["status": "listening", "port": Int(endpoint.port)]
            case .failed(let error): ["status": "failed", "reason": error.message(.english)]
            }
        do {
            try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]).write(
                to: telemetryProbe, options: .atomic)
        } catch {
            logger.error("telemetry probe not written: \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Stops the receiver before the app quits.
    func stopTelemetry() {
        claudeTelemetry?.apply(ExtrasSettings(otlp: false))
    }

    /// Hooks reach the app through `<state>/smalti.sock`. If another instance of this build owns it, this one runs
    /// without agent states and says so.
    private func listenForAgents(on socket: URL, controller: TilingController) {
        do {
            let telemetry = try UnixSocketTelemetry(socketFile: socket, clock: { .now }, texts: .current)
            self.telemetry = telemetry
            let events = telemetry.events()
            let requests = telemetry.requests()
            Task { [weak self] in
                for await request in requests { self?.approvals?.receive(request) }
            }
            // Final review: a hook Claude cancelled takes its card away.
            let cancellations = telemetry.cancellations()
            Task { [weak self] in
                for await id in cancellations {
                    self?.approvals?.cancel(id)
                    self?.reviews?.cancel(id)
                }
            }
            // F10: what Neovim's review mode decided; only the review's own pane counts.
            let reviewActions = telemetry.reviewActions()
            Task { [weak self] in
                for await action in reviewActions { self?.reviews?.handle(action) }
            }
            Task { [weak self] in
                for await event in events {
                    // The window that holds the pane applies it; the others ignore a pane they do not have.
                    self?.compositions.forEach { $0.controller.handle(event) }
                    self?.observatory?.agentEvent(event)
                    // F10: a review decided after its deadline reaches the agent once it waits.
                    if self?.isAgentWaiting(event.pane) == true { self?.reviews?.agentWaiting(in: event.pane) }
                    // F5 "Agentes que esperan": the quiet prompts of the workspace show it without a keypress.
                    if let workspace = self?.workspace(containing: event.pane)?.id {
                        self?.input?.agentsChanged(in: workspace)
                    }
                }
            }
        } catch IPCError.socketInUse {
            controller.report(.agentSocketInUse)
        } catch {
            logger.error("agent socket unavailable: \(String(describing: error), privacy: .public)")
            controller.report(.agentSocketFailed(String(describing: error)))
        }
    }

    /// F4: the input session over its adapters, and the socket every pane's zsh connects to. User specs live next
    /// to the config file (`~/.config/smalti/completions`), so UI tests with a temporary config never read the real
    /// ones.
    private func startInput(on socket: URL, settings: InputSettings, startup: Startup, engine: GhosttyTerminalEngine) {
        let state = startup.settings.stateDirectory
        let specs = FigSpecs(
            user: startup.settings.configFile.deletingLastPathComponent().appending(path: "completions"),
            runner: GeneratorRunner(timeout: settings.generatorTimeout))
        let ports = InputSession.Ports(
            history: FileCommandHistory(
                file: state.appending(path: "input/history.jsonl"), limit: settings.historyLimit),
            project: FileProjectContext(), completions: specs, predictor: HeuristicPredictor())
        let session = InputSession(ports: ports, settings: settings, clock: { .now })
        let coordinator = InputCoordinator(session: session, provider: engine) { [weak self] pane in
            self?.composition(containing: pane)?.controller.set.workspaces.lazy.flatMap(\.panes)
                .first { $0.id == pane }?.workingDirectory.path
        }
        // F5.6: the same specs as completion, so a spec loaded for Tab colors subcommands too.
        coordinator.highlighter = HighlightLine(paths: FileSystemPathFacts(), completions: specs)
        coordinator.isHighlighting = { [weak self] in
            Self.isHighlighting(self?.controller?.config ?? startup.initial.config)
        }
        connectPrompt(coordinator, startup: startup)
        do {
            try coordinator.start(socketFile: socket)
            input = coordinator
            completionMenu = CompletionMenuController(
                coordinator: coordinator, provider: engine,
                theme: { [weak self] in self?.controller?.theme ?? startup.theme })
            historyPalette = HistoryPaletteController(
                coordinator: coordinator, provider: engine,
                context: (
                    theme: { [weak self] in self?.controller?.theme ?? startup.theme },
                    onOpen: { [weak self] in self?.completionMenu?.close() },
                    returnFocus: { [weak self] pane in self?.composition(containing: pane)?.focusKeyboard(on: pane) }
                ))
        } catch {
            logger.error("input socket unavailable: \(String(describing: error), privacy: .public)")
        }
    }

    /// F5: zsh's `context` → `RenderPrompt` → `prompt`; agents that start waiting re-send it; "Solo símbolo" moves
    /// the context to the pane header.
    private func connectPrompt(_ coordinator: InputCoordinator, startup: Startup) {
        let environment = PromptEnvironment(
            settings: { [weak self] in
                let config = self?.controller?.config ?? startup.initial.config
                return (config.prompt, ThemeCatalog.apply(config.appearance))
            },
            agents: { [weak self] pane in
                self?.workspace(containing: pane)?.waitingAgents(besides: pane) ?? WaitingAgents()
            },
            workspace: { [weak self] pane in self?.workspace(containing: pane)?.id },
            home: FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false),
            copy: .current, now: { Date() },
            highlighting: { [weak self] in Self.isHighlighting(self?.controller?.config ?? startup.initial.config) })
        let render = RenderPrompt(facts: FilePromptFacts(), environment: environment)
        coordinator.renderPrompt = render
        // Only a header that shows the prompt's context changes with it (block 5 review, M2).
        var headers: [PaneID: String] = [:]
        coordinator.onPromptRendered = { [weak self] pane in
            let header = render.headerText(for: pane)
            guard header != headers[pane] else { return }
            headers[pane] = header
            self?.composition(containing: pane)?.controller.refresh()
        }
        promptHeader = { pane in render.headerText(for: pane) }
    }

    /// F5.6: `[input] highlighting`, only while the input channel itself is on.
    private static func isHighlighting(_ config: SmaltiConfig) -> Bool {
        config.input.isEnabled && config.input.isHighlighting
    }

    private func workspace(containing pane: PaneID) -> Workspace? {
        composition(containing: pane)?.controller.set.workspaces.first { $0.panes.contains { $0.id == pane } }
    }

    private static func ipcEndpoints(socket: URL, inputSocket: URL?) -> IPCEndpoints? {
        guard let cli = Bundle.main.resourceURL?.appending(path: "bin/smalti"),
            FileManager.default.isExecutableFile(atPath: cli.path(percentEncoded: false))
        else { return nil }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        return IPCEndpoints(socket: socket, cli: cli, inheritedPath: path, inputSocket: inputSocket)
    }

    // MARK: - Secrets vault (F11)

    /// The vault in `<state>/vault`: the Secure Enclave key (a software one in Debug tests), the sealed file, the
    /// audit, and the socket's `vault` calls answered only for the `smalti` in this bundle (its cdhash, read now).
    private func startVault(_ startup: Startup, cli: URL?) {
        guard let telemetry else { return }
        let settings = startup.settings
        let directory = settings.vaultDirectory
        let fingerprints = HMACFingerprints()
        let session = VaultSession(
            key: Self.vaultKey(settings), store: SealedVaultFile(directory: directory),
            settings: startup.initial.config.vault, now: { .now },
            didRead: { [weak self] vault in
                guard let self, let coordinator = self.vault else { return }
                coordinator.vaultRead(vault, fingerprints: fingerprints)
                secretMasker.replace(with: coordinator.masker)
            })
        let initialSettings = startup.initial.config.vault
        let audit = FileVaultAudit(file: directory.appending(path: "audit.jsonl"), now: { .now })
        let resolve = ResolveSecrets(
            session: session, audit: audit,
            settings: { [weak self] in self?.controller?.config.vault ?? initialSettings }, now: { .now })
        let trees = FileTreeFiles()
        let coordinator = VaultCoordinator(
            session: session, resolve: resolve,
            projectOf: { ProjectIdentity.root(of: $0, files: trees) },
            paneOf: { [weak self] pane in self?.vaultPane(pane) })
        coordinator.onRunsChanged = { [weak self] panes in
            self?.compositions.forEach { $0.controller.showVaultRuns(panes) }
        }
        coordinator.onClosed = { [weak self] in self?.compositions.forEach { $0.vaultClosed() } }
        vault = coordinator
        let migrate = MigrateEnvFile(session: session, files: FileEnvFiles(), now: { .now })
        vaultMigration = MigrationController.Dependencies(
            migrate: migrate, isFirstMigration: { Self.isFirstMigration(in: directory) })
        vaultPanel = VaultPanelController.Dependencies(
            manage: ManageSecrets(session: session, now: { .now }), session: session,
            recovery: RecoveryCopy(session: session, cipher: PassphraseRecovery()), audit: audit,
            missing: { [weak self, weak coordinator] in
                guard let self, let coordinator else { return [] }
                return missingProjects(coordinator.projectCounts)
            }, recoveryFiles: VaultRecoveryFiles(), migrate: migrate,
            unlockMinutes: { [weak self] in (self?.controller?.config.vault ?? initialSettings).unlockMinutes })
        if settings.isScreenLockedAtLaunch { session.screenLocked(true) }
        vaultSleep = VaultLockObserver { [weak coordinator] in coordinator?.close() }
        seedVault(session, settings: settings)
        acceptVaultCalls(on: telemetry, cli: cli, coordinator: coordinator)
    }

    private func acceptVaultCalls(on telemetry: UnixSocketTelemetry, cli: URL?, coordinator: VaultCoordinator) {
        guard let cli, let cdhash = try? CodeSigningCallerVerifier.cdhash(ofBinaryAt: cli.path(percentEncoded: false))
        else {
            logger.error("vault: the bundled smalti has no readable signature; vault calls stay refused")
            return
        }
        telemetry.acceptVault(VaultSocket(verifier: CodeSigningCallerVerifier(expectedCDHash: cdhash)))
        let calls = telemetry.vaultCalls()
        let ends = telemetry.vaultEnds()
        let refusals = telemetry.vaultRefusals()
        Task { [weak coordinator] in for await call in calls { coordinator?.handle(call) } }
        Task { [weak coordinator] in for await end in ends { coordinator?.ended(end) } }
        Task { [weak coordinator] in for await info in refusals { coordinator?.refused(info) } }
    }

    /// The Secure Enclave key; in Debug with `-SmaltiVaultSoftwareKey YES`, a software key whose "Touch ID" is
    /// `-SmaltiVaultAuthorize` (yes when absent).
    private static func vaultKey(_ settings: LaunchSettings) -> any VaultKey {
        let directory = settings.vaultDirectory
        #if DEBUG
            if settings.usesSoftwareVaultKey {
                let answer = settings.vaultAuthorization ?? true
                return SoftwareVaultKey(keyFile: directory.appending(path: "key.software")) { _ in answer }
            }
        #endif
        return SecureEnclaveVaultKey(blobFile: directory.appending(path: "key.se"))
    }

    /// Debug tests: `-SmaltiVaultSeed` writes its secrets into the vault, which then closes, so the next request
    /// asks for "Touch ID" as a real one would.
    private func seedVault(_ session: VaultSession, settings: LaunchSettings) {
        #if DEBUG
            guard let file = settings.vaultSeed, let data = try? Data(contentsOf: file),
                let seed = try? JSONDecoder().decode([String: [String: [String: String]]].self, from: data)
            else { return }
            Task {
                try? await session.update(reason: "seed") { vault in  // strings-catalog: keep
                    for (project, environments) in seed {
                        for (environment, secrets) in environments {
                            for (name, value) in secrets {
                                guard let reference = SecretReference(parsing: "smalti://\(environment)/\(name)")
                                else { continue }
                                vault.set(Array(value.utf8), for: reference, in: ProjectKey(path: project), at: .now)
                            }
                        }
                    }
                }
                session.close()
            }
        #endif
    }

    /// The vault's projects whose folder is gone, named with `~`.
    private func missingProjects(_ counts: [ProjectKey: Int]) -> [MissingVaultProject] {
        counts.filter { !Self.folderExists($0.key.path) }.sorted { $0.key < $1.key }.map {
            MissingVaultProject(key: $0.key, path: displayPath($0.key.path), count: $0.value)
        }
    }

    private static func folderExists(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private func displayPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        guard let folder = try? WorkingDirectory(path: path), let user = try? WorkingDirectory(path: home) else {
            return path
        }
        return folder.abbreviated(home: user)
    }

    /// The vault project of a workspace's focused pane.
    private func vaultTarget(_ workspace: Workspace) -> VaultPanelController.Target? {
        guard let vault, let pane = workspace.focusedPane,
            let directory = workspace.panes.first(where: { $0.id == pane })?.workingDirectory.path
        else { return nil }
        let project = vault.project(of: directory)
        return VaultPanelController.Target(
            project: project, displayPath: displayPath(project.path),
            checkout: ProjectIdentity.checkout(of: directory, files: FileTreeFiles()))
    }

    /// Spec F11: the reminder of the recovery copy goes with the first migration only; a mark next to the vault
    /// remembers it was shown.
    private static func isFirstMigration(in directory: URL) -> Bool {
        let mark = directory.appending(path: "recovery-reminded")
        guard !FileManager.default.fileExists(atPath: mark.path(percentEncoded: false)) else { return false }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return FileManager.default.createFile(atPath: mark.path(percentEncoded: false), contents: Data())
    }

    /// ⌘K's `.env*` files of the checkout a folder is in.
    private func envFiles(in directory: String?) -> [MigratableEnvFile] {
        guard let directory, let migrate = vaultMigration?.migrate else { return [] }
        return migrate.files(in: ProjectIdentity.checkout(of: directory, files: FileTreeFiles()))
    }

    private func vaultPane(_ pane: PaneID) -> VaultCoordinator.Pane? {
        guard let workspace = workspace(containing: pane), let index = workspace.index(of: pane),
            let found = workspace.panes.first(where: { $0.id == pane })
        else { return nil }
        return VaultCoordinator.Pane(label: "\(workspace.name) · \(index)", hasAgent: found.agent != nil)
    }

    // MARK: - Agent guards (F7.5)

    /// The agents' dependencies plus the approvals: one queue for the app, its timer, and what ⌘K lists.
    private func guardedAgents(_ base: TilingController.AgentDependencies, startup: Startup)
        -> TilingController.AgentDependencies
    {
        let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        let fixedRoot = startup.settings.projectPermissionsRoot
        let projectRoot: (String) -> String = { directory in
            fixedRoot ?? ClaudeProjectPermissions.projectRoot(containing: directory)
        }
        let approvals = AgentApprovals(
            home: home, timeout: startup.settings.approvalTimeout, texts: .current, projectRoot: projectRoot)
        delegateAfterOverride = startup.settings.delegateAfterSeconds
        approvals.settings = guardSettings(startup.initial.config.guards)
        // A1: approved-for-good commands, as keyed digests next to the session state.
        let state = startup.settings.stateDirectory
        let remembered = RememberedApprovals(
            store: FileApprovedCommands(directory: state), digest: KeyedCommandDigest(directory: state))
        approvals.remembered = remembered
        approvals.onChange = { [weak self] change in self?.approvalChanged(change) }
        self.approvals = approvals
        let drafts = FileReviewDrafts(directory: state.appending(path: "reviews"))
        reviewDrafts = drafts
        let reviews = IntegrationReviews(
            changes: GitReviewChanges(), drafts: drafts,
            context: .init(texts: .current, home: home, timeout: startup.settings.approvalTimeout))
        reviews.settings = startup.initial.config.review
        reviews.onChange = { [weak self] change in self?.reviewChanged(change) }
        reviews.isAgentWaiting = { [weak self] pane in self?.isAgentWaiting(pane) ?? false }
        reviews.sessionOf = { [weak self] pane in
            self?.composition(containing: pane)?.controller.set.workspaces.lazy.compactMap { workspace in
                workspace.panes.first { $0.id == pane }?.agent?.sessionID
            }.first
        }
        approvals.followUp = reviews
        self.reviews = reviews
        watchScreenLock(lockedAtLaunch: startup.settings.isScreenLockedAtLaunch)
        var agents = base
        agents.guards = TilingController.GuardDependencies(
            approvals: approvals, entries: { [weak self] in self?.approvalEntries() ?? [] },
            panesChanged: { [weak self] in self?.retainApprovals() },
            secrets: ProtectProjectSecrets(permissions: ClaudeProjectPermissions(), home: home),
            projectRoot: projectRoot, remembered: remembered, reviews: reviews,
            reviewEntries: { [weak self] in self?.reviewEntries() ?? [] },
            reviewOf: { [weak self] pane in self?.review(of: pane) },
            hasReviewEditor: { [weak self] in self?.reviewCoordinator?.hasEditor ?? true })
        agents.vaultCatalog = { [weak self] directory in
            guard let self else { return nil }
            return vault?.catalog(directory: directory, exists: Self.folderExists, files: envFiles(in: directory))
        }
        return agents
    }

    // MARK: - Review before integrating (F10)

    /// The review panes: Smalti's Neovim review mode, with a Neovim 0.10 or later found once at launch.
    private func startReviews(_ startup: Startup, engine: GhosttyTerminalEngine, cli: URL?) {
        guard let reviews, let cli else { return }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        let explicit = startup.settings.reviewNvim
        let settings = ReviewCoordinator.Settings(
            findNvim: { await ReviewLaunch.supportedNvim(explicit: explicit, path: path) }, cli: cli,
            socketDirectory: Self.editorSocketDirectory(startup.settings),
            reviewsDirectory: startup.settings.stateDirectory.appending(path: "reviews"),
            draftPath: { [weak self] id in self?.reviewDrafts?.draftPath(for: id) ?? "" },
            colors: { [weak self] in ReviewManifest.Colors.from(self?.controller?.theme ?? startup.theme) })
        let coordinator = ReviewCoordinator(
            reviews: reviews, settings: settings,
            ports: .init(typing: engine, host: { [weak self] pane in self?.composition(containing: pane)?.controller }))
        coordinator.onEditorKnown = { [weak self] in self?.compositions.forEach { $0.controller.refresh() } }
        reviewCoordinator = coordinator
    }

    private func reviewChanged(_ change: ReviewChange) {
        reviewCoordinator?.handle(change)
        compositions.forEach { $0.controller.handleReview(change) }
        scheduleReviewExpiry()
    }

    /// The waiting reviews of every window, with their workspace's name.
    private func reviewEntries() -> [ReviewEntry] {
        (reviews?.allPending ?? []).compactMap { review in
            let set = composition(containing: review.pane)?.controller.set
            let workspace = set?.workspace(containing: review.pane).flatMap { id in
                set?.workspaces.first { $0.id == id }?.name
            }
            return workspace.map {
                ReviewEntry(
                    review: review, workspace: $0,
                    canReopen: reviewCoordinator?.editor(of: review.id) == nil && review.changeSet != nil
                        && reviewCoordinator?.hasEditor == true)
            }
        }
    }

    /// The review a pane's keys decide: its agent's, or the one its Neovim review mode shows.
    private func review(of pane: PaneID) -> PendingReview? {
        reviews?.pending(in: pane)
            ?? reviews?.allPending.first { reviewCoordinator?.editor(of: $0.id) == pane }
    }

    private func isAgentWaiting(_ pane: PaneID) -> Bool {
        composition(containing: pane)?.controller.isAgentWaiting(pane) ?? false
    }

    /// One timer, for the nearest review deadline.
    private func scheduleReviewExpiry() {
        reviewTimer?.invalidate()
        reviewTimer = nil
        guard let deadline = reviews?.nextDeadline else { return }
        let timer = Timer(timeInterval: max(0, deadline.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.reviews?.expire(now: Date())
                self?.scheduleReviewExpiry()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        reviewTimer = timer
    }

    /// `[guards]` with the tests' delegation delay, when one was given.
    private func guardSettings(_ configured: GuardSettings) -> GuardSettings {
        var settings = configured
        if let seconds = delegateAfterOverride { settings.delegateAfterSeconds = seconds }
        return settings
    }

    /// A1: a locked screen hands every waiting approval to Claude; the tests start locked with a flag.
    private func watchScreenLock(lockedAtLaunch: Bool) {
        let observer = ScreenLockObserver { [weak self] isLocked in
            self?.approvals?.screenLocked(isLocked)
            self?.vault?.screenLocked(isLocked)
            self?.scheduleApprovalExpiry()
        }
        screenLock = observer
        if lockedAtLaunch { approvals?.screenLocked(true) }
    }

    private func approvalChanged(_ change: AgentApprovalChange) {
        compositions.forEach { $0.controller.handleApproval(change) }
        scheduleApprovalExpiry()
    }

    /// One timer, for the nearest deadline.
    private func scheduleApprovalExpiry() {
        approvalTimer?.invalidate()
        approvalTimer = nil
        guard let deadline = approvals?.nextDeadline else { return }
        // Review 2: in the common modes (an open menu or a live resize does not hold it), and rescheduled after every
        // firing, even when the clock went back and nothing expired.
        let timer = Timer(timeInterval: max(0, deadline.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.approvals?.expire(now: Date())
                self?.scheduleApprovalExpiry()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        approvalTimer = timer
    }

    /// The waiting commands of every window, oldest first, with their workspace's name.
    private func approvalEntries() -> [ApprovalEntry] {
        (approvals?.allPending ?? []).compactMap { approval in
            let set = composition(containing: approval.pane)?.controller.set
            let workspace = set?.workspace(containing: approval.pane).flatMap { id in
                set?.workspaces.first { $0.id == id }?.name
            }
            return workspace.map { ApprovalEntry(approval: approval, workspace: $0) }
        }
    }

    /// Requests of panes no window has any more are denied.
    private func retainApprovals() {
        let panes = Set(compositions.flatMap { $0.controller.set.workspaces.flatMap(\.panes).map(\.id) })
        approvals?.retain(panes)
        // F10: a review whose agent pane is gone is denied; a review pane gone is a review closed undecided.
        for review in reviews?.allPending ?? [] where !panes.contains(review.pane) { reviews?.paneClosed(review.pane) }
        reviewCoordinator?.retain(panes)
    }

    /// The Claude integration and its state, asked once at launch (F5.6).
    private static func agentDependencies(notifier: any Notifier, claudecode: ClaudecodeNvimInstaller)
        -> TilingController.AgentDependencies
    {
        let integrations: [IntegrationID: ClaudeIntegrationStatus] = [
            .claudePlugin: ClaudeIntegrationStatus(integration: claudeIntegration()),
            .claudecodeNvim: ClaudeIntegrationStatus(integration: claudecode),
        ]
        integrations.values.forEach { $0.refresh(forced: true) }
        return TilingController.AgentDependencies(
            notifier: notifier, integrations: integrations,
            // Replaced per window in `makeController`: "visible" is that window's, not the app's.
            isAppActive: { NSApp.isActive })
    }

    /// `claude` is wherever the user's interactive zsh puts it; `SMALTI=1` keeps that shell out of tmux. UI tests
    /// pass a fake one with `-SmaltiClaudeCommand` (F5.6), so the real `~/.claude` is never touched.
    private static func claudeIntegration() -> ClaudePluginInstaller {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let source = Bundle.main.resourceURL?.appending(path: "claude-plugin") ?? home
        let environment = ProcessInfo.processInfo.environment.merging(["SMALTI": "1"]) { _, smalti in smalti }
        // UI tests: a fake `claude` run by a shell without startup files, never the user's login shell (F5.6).
        let fake = UserDefaults.standard.string(forKey: "SmaltiClaudeCommand")
        // Shared by both builds on purpose; an isolated launch (`-SmaltiStatePath`, UI tests) keeps it in its own
        // state, so installing from a test never rewrites the daily Smalti's copy (F5.6).
        let shared = home.appending(path: "Library/Application Support/Smalti")
        let state = UserDefaults.standard.string(forKey: "SmaltiStatePath").map { URL(filePath: $0) } ?? shared
        return ClaudePluginInstaller(
            pluginSource: source, installDirectory: state.appending(path: "claude-plugin"),
            runner: ShellCommandRunner(
                shell: fake == nil ? ["/bin/zsh", "-lic"] : ["/bin/zsh", "-fc"], environment: environment),
            command: fake.map { ["/bin/sh", $0] } ?? ["claude"])
    }

    /// The observatory refreshes fast while any window shows it.
    private func observatoryOpenChanged() {
        observatory?.isObservatoryOpen = compositions.contains(where: \.isObservatoryOpen)
    }

    private var isConfirmingQuit = false

    /// ⌘Q: asks in the front window when something runs in any window or workspace; `answer` gets the choice (true
    /// at once when nothing runs). The app comes forward first (hidden, minimized, or quitting from the Dock or a
    /// logout) so the question is never asked out of sight; a repeated ⌘Q while it asks adds no second question.
    func confirmQuit(_ answer: @escaping (Bool) -> Void) {
        guard let windows = windowSet(), let front, let settings = controller?.config.window else {
            answer(true)
            return
        }
        guard !isConfirmingQuit else {
            answer(false)
            return
        }
        let busy =
            engine.map { RunningPrograms(engine: $0, texts: .current).busy(in: windows) }
            ?? CloseGuard.busyPanes(in: windows, texts: .current)
        let count = CloseGuard.windowsWithBusyPanes(busy, in: windows)
        guard
            let question = CloseGuard.question(
                for: .quit(windowCount: count), busy: busy, settings: settings, texts: .current)
        else {
            answer(true)
            return
        }
        isConfirmingQuit = true
        NSApp.unhide(nil)
        NSApp.activate()
        if front.window.isMiniaturized { front.window.deminiaturize(nil) }
        front.window.makeKeyAndOrderFront(nil)
        CloseConfirmation.ask(question, in: front.window) { [weak self] confirmed in
            self?.isConfirmingQuit = false
            answer(confirmed)
        }
    }

    /// `applicationShouldTerminate`: saves everything, scrollback included, before the app quits.
    /// F6: every window's Smalti Neovims, for the session.
    private func editorPositions() async -> [PaneID: EditorPosition] {
        var all: [PaneID: EditorPosition] = [:]
        for composition in compositions {
            all.merge(await composition.controller.editors.positions()) { first, _ in first }
        }
        return all
    }

    func saveForQuit() async {
        // F7.5: every waiting command is denied before the socket closes; nobody would approve it.
        approvals?.stop()
        reviews?.stop()
        // F7.7 review 2: an open welcome card puts its previewed theme back (quitting skips `close`'s overlays).
        compositions.forEach { $0.closeOverlays() }
        // Block 4 review (I1): an Appearance change of the last 300 ms is written before quitting.
        appearance?.saveIfPending()
        secureInput.releaseAll()
        windowsChanged()
        await sessionKeeper?.saveForQuit()
        telemetry?.stop()
        observatory?.stop()
        input?.stop()
    }

    /// Writes the transcripts index's pending changes, giving up after a second so quitting never hangs.
    func persistObservatory() async {
        guard let transcripts else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await transcripts.persistIndex() }
            group.addTask { try? await Task.sleep(for: Self.persistTimeout) }
            await group.next()
            group.cancelAll()
        }
    }

    /// `configFile` lives in this build's state directory, so a development build never rewrites the daily one's.
    private func makeRuntime(
        _ appearance: TerminalAppearance, configFile: URL
    ) throws(TerminalEngineError) -> GhosttyRuntime {
        try GhosttyProcess.ensureInitialized(resourcesDirectory: Bundle.main.resourceURL?.appending(path: "ghostty"))
        let config = try GhosttyConfig.load(
            text: GhosttyConfigText.render(appearance), writingTo: configFile)
        return try GhosttyRuntime(config: config, texts: .current)
    }

    private func homeDirectory() throws(TerminalEngineError) -> WorkingDirectory {
        let path = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        do {
            return try WorkingDirectory(path: path)
        } catch {
            throw .surfaceCreationFailed(workingDirectory: path, reason: .homeNotAbsolute)
        }
    }

    private func fail(_ error: TerminalEngineError) {
        logger.error("terminal engine failed: \(String(describing: error), privacy: .public)")
        let alert = NSAlert()
        alert.messageText = String(localized: "Smalti couldn’t start the terminal")
        alert.informativeText = EngineErrorText.describe(error)
        alert.runModal()
        NSApp.terminate(nil)
    }

    private static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }
}
