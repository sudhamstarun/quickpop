import Foundation
import Testing
@testable import QuickPopCore

private final class MockCommandRunner: CommandRunning, @unchecked Sendable {
    struct Invocation: Equatable {
        let executable: String
        let arguments: [String]
    }

    var invocations: [Invocation] = []
    var executables: [String: String] = [
        "tmux": "/opt/homebrew/bin/tmux",
        "nvim": "/opt/homebrew/bin/nvim",
        "lsof": "/usr/sbin/lsof",
    ]
    var handler: (String, [String]) -> CommandResult

    init(handler: @escaping (String, [String]) -> CommandResult) {
        self.handler = handler
    }

    func run(executable: String, arguments: [String], environment: [String: String]?) -> CommandResult {
        invocations.append(Invocation(executable: executable, arguments: arguments))
        return handler(executable, arguments)
    }

    func findExecutable(named: String, override: String?) -> String? {
        if let override, !override.isEmpty {
            return override
        }
        return executables[named]
    }
}

@Suite("Router")
struct RouterTests {
    @Test func reusesExistingNeovimPaneViaRPC() {
        let runner = MockCommandRunner { exec, args in
            if exec.hasSuffix("tmux"), args.first == "list-clients" {
                return CommandResult(exitCode: 0, stdout: "/dev/ttys004\t1798537375\t9\t1002\txterm-ghostty\n")
            }
            if exec.hasSuffix("tmux"), args.first == "list-panes" {
                return CommandResult(exitCode: 0, stdout: "9\t1\t%7\t555\tnvim\t0\t1\t120\t40\t/tmp\n")
            }
            if exec == "/bin/ps" {
                return CommandResult(exitCode: 0, stdout: "555 100 /opt/homebrew/bin/nvim\n")
            }
            if exec.hasSuffix("lsof") {
                return CommandResult(exitCode: 0, stdout: "p555\nf8\nn/tmp/nvim.555.0\n")
            }
            return CommandResult(exitCode: 0)
        }

        let config = QuickPopConfig(focusTerminal: false)
        let router = Router(config: config, runner: runner, logger: QuickPopLogger(debugEnabled: false))
        let target = OpenTarget(path: "/tmp/hello.swift", line: 42, column: 5, rawInput: "file:///tmp/hello.swift#L42C5")

        let outcome = router.route(target: target)
        guard case let .reusedNeovim(paneId, socketPath, _, _) = outcome else {
            Issue.record("Expected reusedNeovim, got \(outcome)")
            return
        }
        #expect(paneId == "%7")
        #expect(socketPath == "/tmp/nvim.555.0")

        #expect(runner.invocations.contains(where: {
            $0.executable == "/opt/homebrew/bin/nvim" &&
            $0.arguments == ["--server", "/tmp/nvim.555.0", "--remote", "/tmp/hello.swift"]
        }))
        #expect(runner.invocations.contains(where: {
            $0.executable == "/opt/homebrew/bin/nvim" &&
            $0.arguments == ["--server", "/tmp/nvim.555.0", "--remote-expr", "cursor(42,5)"]
        }))
        #expect(runner.invocations.contains(where: {
            $0.executable == "/opt/homebrew/bin/tmux" &&
            $0.arguments == ["select-pane", "-t", "%7"]
        }))
    }

    @Test func opensNewSplitWhenNoNeovimPaneExists() {
        let runner = MockCommandRunner { exec, args in
            if exec.hasSuffix("tmux"), args.first == "list-clients" {
                return CommandResult(exitCode: 0, stdout: "/dev/ttys004\t1798537375\t9\t1002\txterm-ghostty\n")
            }
            if exec.hasSuffix("tmux"), args.first == "list-panes" {
                return CommandResult(exitCode: 0, stdout: "9\t1\t%2\t42030\tagy\t1\t1\t140\t40\t/tmp\n")
            }
            if exec == "/bin/ps" {
                return CommandResult(exitCode: 0, stdout: "42030 100 agy\n")
            }
            return CommandResult(exitCode: 0)
        }

        let config = QuickPopConfig(splitDirection: .horizontal, focusTerminal: false)
        let router = Router(config: config, runner: runner, logger: QuickPopLogger(debugEnabled: false))
        let target = OpenTarget(path: "/tmp/file.py", line: 12, rawInput: "file:///tmp/file.py#L12")

        let outcome = router.route(target: target)
        guard case let .openedSplit(session, _, _) = outcome else {
            Issue.record("Expected openedSplit, got \(outcome)")
            return
        }
        #expect(session == "9")

        #expect(runner.invocations.contains(where: {
            $0.executable == "/opt/homebrew/bin/tmux" &&
            $0.arguments == [
                "split-window", "-h", "-t", "%2", "-c", "/tmp", "--",
                "/opt/homebrew/bin/nvim", "+12", "--", "/tmp/file.py",
            ]
        }))
    }

    @Test func fallsBackWhenNoTmuxClientAttached() {
        let runner = MockCommandRunner { exec, args in
            if exec.hasSuffix("tmux"), args.first == "list-clients" {
                return CommandResult(exitCode: 1, stderr: "no server running")
            }
            return CommandResult(exitCode: 0)
        }

        var config = QuickPopConfig(focusTerminal: false)
        config.fallbackApp = "com.apple.TextEdit"
        let router = Router(config: config, runner: runner, logger: QuickPopLogger(debugEnabled: false))
        let target = OpenTarget(path: "/tmp/readme.md", rawInput: "file:///tmp/readme.md")

        let outcome = router.route(target: target)
        guard case let .openedFallback(bundleID, _) = outcome else {
            Issue.record("Expected openedFallback, got \(outcome)")
            return
        }
        #expect(bundleID == "com.apple.TextEdit")
        #expect(runner.invocations.contains(where: {
            $0.executable == "/usr/bin/open" &&
            $0.arguments == ["-b", "com.apple.TextEdit", "/tmp/readme.md"]
        }))
    }
}
