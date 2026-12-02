import Foundation
import Testing

@testable import ProjectContextAdapter

/// F10 final review (C1): the runner never loses output that arrived while it was finishing, even under load.
/// They load the machine on purpose (hundreds of processes), which would slow the timing checks of the other suites
/// running beside them: on demand, `SMALTI_STRESS=1 swift test --package-path Packages/ProjectContextAdapter
/// --filter CommandRunnerTests`. Before the fix, `shortOutputsAreNeverLost` failed 2 runs out of 3.
@Suite(
    "Command runner output", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["SMALTI_STRESS"] == "1", "stress tests run on demand"))
struct CommandRunnerTests {
    /// Short outputs that land right as the process ends (as git's do) are the ones a finishing race drops.
    @Test func shortOutputsAreNeverLost() async throws {
        let runner = SystemCommandRunner()
        var lost = 0
        for _ in 0..<15 {
            lost += await withTaskGroup(of: Int.self) { group in
                for index in 0..<60 {
                    group.addTask {
                        let text = try? await runner.run(
                            "/bin/echo", ["line-\(index)"], in: "/tmp", timeout: .seconds(20))
                        return text == "line-\(index)\n" ? 0 : 1
                    }
                }
                var sum = 0
                for await missing in group { sum += missing }
                return sum
            }
        }

        #expect(lost == 0)
    }

    @Test func everyByteArrivesUnderLoad() async throws {
        let runner = SystemCommandRunner()
        let size = 150_000
        let counts = await withTaskGroup(of: Int.self) { group in
            for _ in 0..<120 {
                group.addTask {
                    let text = try? await runner.run(
                        "/bin/sh", ["-c", "head -c \(size) /dev/zero | tr '\\\\0' a"], in: "/tmp",
                        timeout: .seconds(20))
                    return text?.utf8.count ?? -1
                }
            }
            var all: [Int] = []
            for await count in group { all.append(count) }
            return all
        }

        #expect(counts.filter { $0 != size }.isEmpty, "short outputs: \(counts.filter { $0 != size })")
    }
}
