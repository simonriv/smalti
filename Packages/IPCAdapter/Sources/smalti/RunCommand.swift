import Darwin
import Foundation
import SmaltiCore
import SmaltiIPCProtocol

/// `smalti run` (spec F11): resolves the `smalti://` references of its environment and `.env*` files through the app,
/// injects the values only into its child and masks them in everything the child prints. Without references it is
/// the program itself (`execvp`). Exit: the child's, or 64 (usage), 66 (`--env-file`), 69 (no app), 77 (refused),
/// 78 (missing or clashing references), 126/127 (the program could not start).
enum RunCommand {
    static let filteredVariable = "SMALTI_RUN_FILTERED"
    /// Internal: not a command for people, only the first step of the child `smalti run` starts in a terminal.
    static let attachTerminal = "__attach-terminal"

    /// The child starts as `smalti __attach-terminal <programa…>`, already leading its own session with its
    /// terminal: on macOS `posix_spawn` cannot make that terminal the controlling one (the open runs before the new
    /// session), so this step does it (`TIOCSCTTY`) and supervises the program (`TerminalSupervisor`). Without it a
    /// program that is not a shell (`node`, `npm`) would get no ⌃C, and ⌃Z would not stop a raw-mode program.
    static func attachTerminalAndBecome(_ argv: [String], environment: [String: String]) -> Never {
        let texts = VaultTexts.texts(CLILanguage.resolve(environment: environment))
        guard !argv.isEmpty else { leave(texts.runUsage, status: 64) }
        TerminalSupervisor.supervise(argv) { failure in
            leave(texts.runFailed(["cause": argv[0]]), status: failure.exitStatus)
        }
    }

    /// The supervised program's first step: once its group owns the terminal, it becomes the program.
    static func becomeInForeground(_ argv: [String], environment: [String: String]) -> Never {
        let texts = VaultTexts.texts(CLILanguage.resolve(environment: environment))
        guard !argv.isEmpty else { leave(texts.runUsage, status: 64) }
        TerminalSupervisor.waitForTheTerminal()
        become(argv, environment: nil, texts: texts)
    }

    static func run(_ arguments: [String], environment: [String: String]) -> Never {
        let texts = VaultTexts.texts(CLILanguage.resolve(environment: environment))
        let options: RunOptions
        do { options = try RunOptions.parse(arguments) } catch { leave(texts.runUsage, status: 64) }
        let directory = FileManager.default.currentDirectoryPath
        let root = ProjectIdentity.root(of: directory, files: CLITreeFiles()).path
        let sources = RunSources(
            environment: environment, directory: directory, root: CheckoutRoot.of(directory, files: CLITreeFiles()),
            envFiles: options.envFiles)
        let references: [String: SecretReference]
        switch RunReferences.collect(sources, chosen: options.environment) {
        case .success(let found): references = found
        case .failure(let problem): leave(message(for: problem, texts), status: status(for: problem))
        }
        let argv = [options.program] + options.arguments
        guard !references.isEmpty else { become(argv, environment: nil, texts: texts) }
        guard let socket = environment["SMALTI_SOCKET"], !socket.isEmpty else {
            leave(texts.runUnavailable, status: 69)
        }
        let request = VaultWire.Request(
            pane: environment["SMALTI_PANE_ID"] ?? "", directory: directory, references: references.mapValues(\.text),
            program: options.program, arguments: options.arguments)
        guard let (channel, response) = try? VaultChannel.open(request, socket: socket) else {
            leave(texts.runUnavailable, status: 69)
        }
        if let error = response.error {
            channel.finish(nil)
            guard error == VaultWire.ErrorCode.disabled else {
                let project = URL(filePath: root).lastPathComponent
                leave(
                    message(forError: error, detail: response.detail ?? [], project: project, texts),
                    status: VaultWire.exitStatus(forError: error))
            }
            warn(texts.runDisabled(["references": references.values.map(\.text).sorted().joined(separator: ", ")]))
            become(argv, environment: nil, texts: texts)
        }
        guard let values = response.decodedValues(), Set(values.keys) == Set(references.keys) else {
            channel.finish(nil)
            leave(texts.runUnavailable, status: 69)
        }
        let secrets = SecretBuffers(values)
        guard environment[filteredVariable] != OutputIdentity.current() else {
            // An outer `smalti run` already filters where this output goes: no second filter. Anywhere else (a
            // file, a pipe an agent reads) the output is filtered again (review 1, I4).
            channel.finish(nil)
            become(argv, environment: EnvironmentBlock(plain: environment, secrets: secrets.values), texts: texts)
        }
        let status = filtered(
            argv, secrets: secrets, references: references, environment: environment, channel: channel, texts: texts)
        secrets.wipe()
        end(status)
    }

    /// Runs the child behind the filter and tells the app how it ended; the wait status, or a spawn failure's exit.
    private static func filtered(
        _ argv: [String], secrets: SecretBuffers, references: [String: SecretReference], environment: [String: String],
        channel: VaultChannel, texts: VaultTexts
    ) -> Int32 {
        let patterns = secrets.values.flatMap { name, value in
            let replacement = Array((references[name]?.text ?? name).utf8)
            return SecretVariants.fragments(of: value).map { MaskPattern(bytes: $0, replacement: replacement) }
        }
        let run = FilteredRun(patterns: patterns)
        var plain = environment
        plain[filteredVariable] = run.prepare()
        let block = EnvironmentBlock(plain: plain, secrets: secrets.values)
        do {
            try run.start(argv, environment: block)
        } catch {
            block.wipe()
            block.free()
            channel.finish(VaultWire.End(exitStatus: error.exitStatus, signal: nil, replacements: 0))
            warn(error == .notFound ? texts.runNotFound(["program": argv[0]]) : texts.runFailed(["cause": argv[0]]))
            return error.exitStatus << 8
        }
        block.wipe()
        block.free()
        let outcome = run.wait()
        let signal = WaitStatus.isSignaled(outcome.status) ? WaitStatus.signal(outcome.status) : nil
        channel.finish(
            VaultWire.End(
                exitStatus: signal == nil ? WaitStatus.exitCode(outcome.status) : nil, signal: signal,
                replacements: outcome.replacements))
        return outcome.status
    }

    /// Becomes the program, keeping this pid: no filter, nothing to wait for.
    private static func become(_ argv: [String], environment: EnvironmentBlock?, texts: VaultTexts) -> Never {
        let failure = ChildProcess.replace(argv, environment: environment?.pointers ?? currentEnvironment())
        environment?.wipe()
        leave(
            failure == .notFound ? texts.runNotFound(["program": argv[0]]) : texts.runFailed(["cause": argv[0]]),
            status: failure.exitStatus)
    }

    private static func currentEnvironment() -> [UnsafeMutablePointer<CChar>?] {
        var pointers: [UnsafeMutablePointer<CChar>?] = []
        var cursor = environ
        while let entry = cursor.pointee {
            pointers.append(entry)
            cursor += 1
        }
        return pointers + [nil]
    }

    /// Exits like the child: its code, or the same signal.
    private static func end(_ status: Int32) -> Never {
        if WaitStatus.isSignaled(status) { SignalRelay.reraise(WaitStatus.signal(status)) }
        exit(WaitStatus.exitCode(status))
    }

    private static func message(for problem: RunProblem, _ texts: VaultTexts) -> String {
        switch problem {
        case .usage: texts.runUsage
        case .conflict(let variables, let environments):
            texts.runConflict([
                "variables": variables.joined(separator: ", "), "environments": environments.joined(separator: ", "),
            ])
        case .unreadable(let path): texts.runFailed(["cause": path])
        }
    }

    private static func status(for problem: RunProblem) -> Int32 {
        switch problem {
        case .usage: 64
        case .conflict: 78
        case .unreadable: 66
        }
    }

    private static func message(forError code: String, detail: [String], project: String, _ texts: VaultTexts)
        -> String
    {
        switch code {
        case "missing": texts.runMissing(["references": detail.joined(separator: ", "), "project": project])
        case "conflict":
            texts.runConflict(["variables": detail.joined(separator: ", "), "environments": "?"])
        case "cancelled": texts.runCancelled
        case "screenLocked": texts.runScreenLocked
        case VaultWire.ErrorCode.untrustedCaller: texts.runUntrusted
        case VaultWire.ErrorCode.unreachable: texts.runUnavailable
        default: texts.runFailed(["cause": detail.isEmpty ? code : detail.joined(separator: ": ")])
        }
    }

    private static func warn(_ text: String) {
        OutputPump.writeAll(Array((text + "\n").utf8), to: STDERR_FILENO)
    }

    private static func leave(_ text: String, status: Int32) -> Never {
        warn(text)
        exit(status)
    }
}

/// Where stdout and stderr go, as `device:inode` pairs: an outer `smalti run` exports its child's, and an inner one
/// whose output goes to the same places knows it is already filtered.
enum OutputIdentity {
    static func current() -> String {
        of([STDOUT_FILENO, STDERR_FILENO])
    }

    static func of(_ descriptors: [Int32]) -> String {
        descriptors.map { fd in
            var info = stat()
            guard fstat(fd, &info) == 0 else { return "?" }
            return "\(info.st_dev):\(info.st_ino)"
        }.joined(separator: "/")
    }
}
