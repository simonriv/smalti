import Darwin
import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == TerminalSupervisor.foreground {
    // F11: internal step of the supervised program; see `RunCommand.becomeInForeground`.
    RunCommand.becomeInForeground(Array(arguments.dropFirst()), environment: ProcessInfo.processInfo.environment)
}
if arguments.first == RunCommand.attachTerminal {
    // F11: internal step of `smalti run`'s child; see `RunCommand.attachTerminalAndBecome`.
    RunCommand.attachTerminalAndBecome(Array(arguments.dropFirst()), environment: ProcessInfo.processInfo.environment)
}
if arguments.first == "run" {
    // F11: before anything reads stdin, which belongs to the child.
    RunCommand.run(Array(arguments.dropFirst()), environment: ProcessInfo.processInfo.environment)
}
if arguments.first == "img" {
    let code = await ImageCommand.run(
        Array(arguments.dropFirst()), in: FileManager.default.currentDirectoryPath, terminal: StandardTerminal())
    exit(code)
}
// A hook pipes its JSON on stdin; nothing is read from a terminal, and only `event` reads at all.
let invocation = Invocation(
    arguments: arguments, environment: ProcessInfo.processInfo.environment,
    input: { isatty(STDIN_FILENO) == 1 ? Data() : FileHandle.standardInput.readDataToEndOfFile() })
exit(EventCommand.run(invocation, transport: SocketTransport()))
