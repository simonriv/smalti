import Foundation

/// Launch arguments, resolved once at startup. Both exist so automated tests never touch the user's own setup:
/// `SmaltiConfigPath` swaps `~/.config/smalti/config.toml`, and `SmaltiShellCommand` runs a shell without startup
/// files (spec R2), and `SmaltiStatePath` swaps the app's state directory (F2). Empty values count as absent.
public struct LaunchSettings: Equatable, Sendable {
    public static let configPathKey = "SmaltiConfigPath"
    public static let shellCommandKey = "SmaltiShellCommand"
    public static let statePathKey = "SmaltiStatePath"
    public static let claudeHomeKey = "SmaltiClaudeHome"
    /// Not a launch argument: the composition root copies this environment variable into the same map.
    public static let claudeConfigDirKey = "CLAUDE_CONFIG_DIR"
    public static let ollamaURLKey = "SmaltiOllamaURL"
    /// F4: the user ZDOTDIR the panes' zsh restores after Ghostty's integration; tests point it at an empty folder.
    public static let userZdotdirKey = "SmaltiUserZdotdir"
    public static let defaultOllamaURL = "http://127.0.0.1:11434"
    /// F6: the harnesses' and Neovim's homes. The `Smalti…` arguments are for tests; the environment variables are
    /// the harnesses' own (the composition root copies them into the same map).
    public static let codexHomeKey = "SmaltiCodexHome"
    public static let codexHomeEnvironmentKey = "CODEX_HOME"
    public static let antigravityHomeKey = "SmaltiAntigravityHome"
    public static let opencodeDatabaseKey = "SmaltiOpenCodeDB"
    public static let opencodeDatabaseEnvironmentKey = "OPENCODE_DB"
    public static let dataHomeEnvironmentKey = "XDG_DATA_HOME"
    public static let configHomeEnvironmentKey = "XDG_CONFIG_HOME"
    public static let nvimConfigHomeKey = "SmaltiNvimConfigHome"
    public static let nvimCommandKey = "SmaltiNvimCommand"
    public static let editorSocketDirectoryKey = "SmaltiEditorSocketDir"
    /// F7 (tests): the managed Claude settings to check instead of the machine's, and a file where the app writes
    /// the telemetry receiver's status.
    public static let managedSettingsKey = "SmaltiManagedSettings"
    public static let telemetryProbeKey = "SmaltiTelemetryProbe"
    public static let telemetryArgumentKeys = [managedSettingsKey, telemetryProbeKey]
    /// F7.5 (tests): how long an approval waits, in seconds.
    public static let approvalTimeoutKey = "SmaltiApprovalTimeoutSeconds"
    /// F7.5 (tests): the project ⌘K writes the secret rules into, instead of the focused pane's.
    public static let projectPermissionsRootKey = "SmaltiProjectPermissionsRoot"
    /// A1 (tests): seconds before an approval goes to Claude, instead of `[guards] delegate_after_seconds`.
    public static let delegateAfterKey = "SmaltiDelegateAfterSeconds"
    /// A1 (tests): `YES` starts as if the screen were locked.
    public static let screenLockedKey = "SmaltiScreenLocked"
    /// F10 (tests): the Neovim the review pane runs, instead of finding one on the `PATH`.
    public static let reviewNvimKey = "SmaltiReviewNvim"
    public static let guardArgumentKeys = [
        approvalTimeoutKey, projectPermissionsRootKey, delegateAfterKey, screenLockedKey, reviewNvimKey,
    ]
    /// F11 (tests): the vault's folder, a software key instead of the Secure Enclave (Debug only) and a fixed answer
    /// instead of Touch ID (`yes` or `no`).
    public static let vaultRootKey = "SmaltiVaultRoot"
    public static let vaultSoftwareKeyKey = "SmaltiVaultSoftwareKey"
    public static let vaultAuthorizeKey = "SmaltiVaultAuthorize"
    /// F11 (tests, Debug only): a JSON file `{"<project>": {"<environment>": {"<NAME>": "<value>"}}}` written into
    /// an empty vault at launch.
    public static let vaultSeedKey = "SmaltiVaultSeed"
    public static let vaultArgumentKeys = [vaultRootKey, vaultSoftwareKeyKey, vaultAuthorizeKey, vaultSeedKey]
    /// Every key the composition root reads, arguments and environment alike.
    public static let harnessArgumentKeys = [
        codexHomeKey, antigravityHomeKey, opencodeDatabaseKey, nvimConfigHomeKey, nvimCommandKey,
        editorSocketDirectoryKey,
    ]
    public static let harnessEnvironmentKeys = [
        codexHomeEnvironmentKey, opencodeDatabaseEnvironmentKey, dataHomeEnvironmentKey, configHomeEnvironmentKey,
    ]
    /// Relative to the home directory.
    public static let userConfigPath = ".config/smalti/config.toml"

    public let configFile: URL
    /// F5: where the UI writes the appearance, next to the config file (`~/.config/smalti/theme.toml`).
    public var themeFile: URL { configFile.deletingLastPathComponent().appending(path: Self.themeFileName) }
    public static let themeFileName = "theme.toml"
    public let shellOverride: TerminalCommand?
    /// Where the app keeps its sessions, layouts and socket: the build's own directory unless a test swaps it.
    public let stateDirectory: URL
    /// Claude Code's home (transcripts and live sessions); tests point it at a fixture and never read the real one.
    public let claudeHome: URL
    /// Ollama's local API.
    public let ollamaURL: URL
    /// Overrides the app's own `ZDOTDIR` for the panes (tests only).
    public let userZdotdir: String?
    /// F6: `$CODEX_HOME`.
    public let codexHome: URL
    /// F6: Antigravity's `antigravity-cli` folder.
    public let antigravityRoot: URL
    /// F6: where OpenCode keeps its data (`$XDG_DATA_HOME`), and its database when named outright.
    public let opencodeDataHome: URL
    public let opencodeDatabase: URL?
    /// F6: Neovim's config folder (the claudecode.nvim installer writes there), the command its panes run and,
    /// for tests, where their sockets go.
    public let nvimConfigHome: URL
    public let nvimCommand: String
    public let editorSocketDirectory: String?
    /// F7: nil uses the machine's managed settings; tests point it at a temporary file.
    public let managedSettings: URL?
    public let telemetryProbe: URL?
    /// F7.5: how long a guarded command waits for the user before it is denied.
    public let approvalTimeout: Double
    /// F10 (tests): `-SmaltiReviewNvim`; nil finds Neovim on the panes' `PATH`.
    public let reviewNvim: String?
    /// A1 (tests): overrides `[guards] delegate_after_seconds`; nil keeps the configuration.
    public let delegateAfterSeconds: Int?
    public let isScreenLockedAtLaunch: Bool
    public let projectPermissionsRoot: String?
    /// F11: `<state>/vault` unless a test swaps it.
    public let vaultDirectory: URL
    public let usesSoftwareVaultKey: Bool
    /// F11 (tests): nil asks Touch ID; true or false answers for it.
    public let vaultAuthorization: Bool?
    public let vaultSeed: URL?

    public init(arguments: [String: String], home: URL, defaultStateDirectory: URL) {
        let value = { (key: String) in arguments[key].flatMap { $0.isEmpty ? nil : $0 } }
        configFile = value(Self.configPathKey).map { URL(filePath: $0) } ?? home.appending(path: Self.userConfigPath)
        shellOverride = value(Self.shellCommandKey).map { .custom($0) }
        stateDirectory = value(Self.statePathKey).map { URL(filePath: $0) } ?? defaultStateDirectory
        claudeHome =
            (value(Self.claudeHomeKey) ?? value(Self.claudeConfigDirKey)).map { URL(filePath: $0) }
            ?? home.appending(path: ".claude")
        ollamaURL = value(Self.ollamaURLKey).flatMap { URL(string: $0) } ?? Self.ollamaFallback
        userZdotdir = value(Self.userZdotdirKey)
        codexHome =
            (value(Self.codexHomeKey) ?? value(Self.codexHomeEnvironmentKey)).map { URL(filePath: $0) }
            ?? home.appending(path: ".codex")
        antigravityRoot =
            value(Self.antigravityHomeKey).map { URL(filePath: $0) } ?? home.appending(path: ".gemini/antigravity-cli")
        opencodeDataHome =
            value(Self.dataHomeEnvironmentKey).map { URL(filePath: $0) } ?? home.appending(path: ".local/share")
        opencodeDatabase = (value(Self.opencodeDatabaseKey) ?? value(Self.opencodeDatabaseEnvironmentKey))
            .flatMap { $0.hasPrefix("/") ? URL(filePath: $0) : nil }
        nvimConfigHome =
            value(Self.nvimConfigHomeKey).map { URL(filePath: $0) }
            ?? (value(Self.configHomeEnvironmentKey).map { URL(filePath: $0) } ?? home.appending(path: ".config"))
            .appending(path: "nvim")
        nvimCommand = value(Self.nvimCommandKey) ?? "nvim"
        editorSocketDirectory = value(Self.editorSocketDirectoryKey)
        managedSettings = value(Self.managedSettingsKey).map { URL(filePath: $0) }
        telemetryProbe = value(Self.telemetryProbeKey).map { URL(filePath: $0) }
        approvalTimeout =
            value(Self.approvalTimeoutKey).flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil }
            ?? AgentApprovals.standardTimeout
        projectPermissionsRoot = value(Self.projectPermissionsRootKey)
        delegateAfterSeconds = value(Self.delegateAfterKey).flatMap(Int.init).flatMap {
            GuardSettings.delegateAfterRange.contains($0) ? $0 : nil
        }
        isScreenLockedAtLaunch = value(Self.screenLockedKey) == "YES"
        reviewNvim = value(Self.reviewNvimKey)
        vaultDirectory = value(Self.vaultRootKey).map { URL(filePath: $0) } ?? stateDirectory.appending(path: "vault")
        usesSoftwareVaultKey = value(Self.vaultSoftwareKeyKey) == "YES"
        vaultAuthorization = ["yes": true, "no": false][value(Self.vaultAuthorizeKey) ?? ""]
        vaultSeed = value(Self.vaultSeedKey).map { URL(filePath: $0) }
    }

    // A literal that always parses; the fallback only exists to keep the type non-optional.
    private static let ollamaFallback = URL(string: defaultOllamaURL) ?? URL(filePath: "/")
}
