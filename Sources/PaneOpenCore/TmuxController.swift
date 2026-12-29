import Foundation

public struct TmuxClient: Sendable, Equatable {
    public let name: String
    public let activity: Int64
    public let session: String
    public let pid: Int32
    public let termName: String

    public init(name: String, activity: Int64, session: String, pid: Int32, termName: String) {
        self.name = name
        self.activity = activity
        self.session = session
        self.pid = pid
        self.termName = termName
    }
}

public struct TmuxPane: Sendable, Equatable {
    public let session: String
    public let windowIndex: String
    public let paneId: String
    public let pid: Int32
    public let currentCommand: String
    public let isActive: Bool
    public let isWindowActive: Bool
    public let width: Int
    public let height: Int
    public let currentPath: String

    public init(
        session: String,
        windowIndex: String,
        paneId: String,
        pid: Int32,
        currentCommand: String,
        isActive: Bool,
        isWindowActive: Bool,
        width: Int,
        height: Int,
        currentPath: String
    ) {
        self.session = session
        self.windowIndex = windowIndex
        self.paneId = paneId
        self.pid = pid
        self.currentCommand = currentCommand
        self.isActive = isActive
        self.isWindowActive = isWindowActive
        self.width = width
        self.height = height
        self.currentPath = currentPath
    }

    public var windowTarget: String {
        "\(session):\(windowIndex)"
    }
}

public struct TmuxController: Sendable {
    public let runner: CommandRunning
    public let config: PaneOpenConfig
    public let logger: PaneOpenLogger

    public init(runner: CommandRunning, config: PaneOpenConfig, logger: PaneOpenLogger) {
        self.runner = runner
        self.config = config
        self.logger = logger
    }

    public func tmuxExecutable() -> String? {
        runner.findExecutable(named: "tmux", override: config.tmuxBin)
    }

    public func socketArguments() -> [String] {
        let socket = config.tmuxSocket.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !socket.isEmpty else { return [] }
        if socket.contains("/") {
            return ["-S", socket]
        }
        return ["-L", socket]
    }

    public func listAttachedClients() -> [TmuxClient] {
        guard let tmux = tmuxExecutable() else {
            logger.debug("tmux executable not found")
            return []
        }

        let format = "#{client_name}\t#{client_activity}\t#{client_session}\t#{client_pid}\t#{client_termname}"
        let args = socketArguments() + ["list-clients", "-F", format]
        let result = runner.run(executable: tmux, arguments: args)
        guard result.succeeded else {
            logger.debug("tmux list-clients failed (code \(result.exitCode)): \(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
            return []
        }

        return Self.parseClients(result.stdout)
    }

    public func mostRecentClient() -> TmuxClient? {
        Self.selectMostRecentClient(listAttachedClients())
    }

    public func listPanes(session: String, scope: ReuseNvimScope) -> [TmuxPane] {
        guard let tmux = tmuxExecutable() else { return [] }

        let format = "#{session_name}\t#{window_index}\t#{pane_id}\t#{pane_pid}\t#{pane_current_command}\t#{pane_active}\t#{window_active}\t#{pane_width}\t#{pane_height}\t#{pane_current_path}"
        var args = socketArguments() + ["list-panes"]
        switch scope {
        case .session:
            args += ["-s", "-t", session]
        case .window, .never:
            args += ["-t", session]
        }
        args += ["-F", format]

        let result = runner.run(executable: tmux, arguments: args)
        guard result.succeeded else {
            logger.debug("tmux list-panes failed: \(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
            return []
        }

        return Self.parsePanes(result.stdout)
    }

    public func focusPane(_ pane: TmuxPane) -> Bool {
        guard let tmux = tmuxExecutable() else { return false }
        let base = socketArguments()
        let winRes = runner.run(executable: tmux, arguments: base + ["select-window", "-t", pane.windowTarget])
        let paneRes = runner.run(executable: tmux, arguments: base + ["select-pane", "-t", pane.paneId])
        return winRes.succeeded && paneRes.succeeded
    }

    public func hasHyperlinksEnabled() -> Bool? {
        guard let tmux = tmuxExecutable() else { return nil }
        let res = runner.run(
            executable: tmux,
            arguments: socketArguments() + ["show-options", "-s", "terminal-features"]
        )
        guard res.succeeded else { return nil }
        return Self.parseHyperlinksEnabled(res.stdout)
    }

    public static func parseHyperlinksEnabled(_ output: String) -> Bool {
        output.lowercased().contains("hyperlinks")
    }

    public func openInNewPane(
        target: OpenTarget,
        client: TmuxClient,
        activePane: TmuxPane?,
        editorExecutable: String,
        editorName: String
    ) -> CommandResult {
        guard let tmux = tmuxExecutable() else {
            return CommandResult(exitCode: -1, stderr: "tmux executable not found")
        }

        let args = Self.buildOpenPaneArguments(
            socketArgs: socketArguments(),
            direction: config.splitDirection,
            splitSize: config.splitSize,
            session: client.session,
            clientName: client.name,
            activePane: activePane,
            editorExecutable: editorExecutable,
            editorName: editorName,
            target: target,
            readOnly: config.readOnly
        )

        logger.debug("Running tmux: \(tmux) \(args.joined(separator: " "))")
        return runner.run(executable: tmux, arguments: args)
    }

    // MARK: - Pure Static Helpers (Unit-Testable)

    public static func parseClients(_ output: String) -> [TmuxClient] {
        var clients: [TmuxClient] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 5,
                  let activity = Int64(fields[1]),
                  let pid = Int32(fields[3]) else {
                continue
            }
            clients.append(TmuxClient(
                name: fields[0],
                activity: activity,
                session: fields[2],
                pid: pid,
                termName: fields[4]
            ))
        }
        return clients
    }

    public static func selectMostRecentClient(_ clients: [TmuxClient]) -> TmuxClient? {
        clients.max(by: { lhs, rhs in
            if lhs.activity != rhs.activity {
                return lhs.activity < rhs.activity
            }
            return lhs.name < rhs.name
        })
    }

    public static func parsePanes(_ output: String) -> [TmuxPane] {
        var panes: [TmuxPane] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 10,
                  let pid = Int32(fields[3]),
                  let width = Int(fields[7]),
                  let height = Int(fields[8]) else {
                continue
            }
            panes.append(TmuxPane(
                session: fields[0],
                windowIndex: fields[1],
                paneId: fields[2],
                pid: pid,
                currentCommand: fields[4],
                isActive: fields[5] == "1",
                isWindowActive: fields[6] == "1",
                width: width,
                height: height,
                currentPath: fields[9]
            ))
        }
        return panes
    }

    public static func resolvedSplitFlag(
        direction: SplitDirection,
        activePane: TmuxPane?
    ) -> String? {
        switch direction {
        case .horizontal:
            return "-h"
        case .vertical:
            return "-v"
        case .auto:
            if let pane = activePane {
                // Terminal cells are roughly 2x taller than wide.
                return pane.width >= max(100, pane.height * 2) ? "-h" : "-v"
            }
            return "-h"
        case .window, .popup:
            return nil
        }
    }

    public static func buildEditorArgv(
        editorExecutable: String,
        editorName: String,
        target: OpenTarget,
        readOnly: Bool = false
    ) -> [String] {
        let baseName = URL(fileURLWithPath: editorName).lastPathComponent.lowercased()

        switch baseName {
        case "hx", "helix":
            // Helix accepts file:line:col directly
            if let line = target.line {
                if let col = target.column {
                    return [editorExecutable, "\(target.path):\(line):\(col)"]
                }
                return [editorExecutable, "\(target.path):\(line)"]
            }
            return [editorExecutable, "--", target.path]

        default:
            // Neovim / Vim: use +call cursor(L,C) or +L, plus -- before path so leading '-' is safe
            var argv = [editorExecutable]
            if readOnly {
                argv.append("-R")
            }
            if let line = target.line {
                if let col = target.column {
                    argv.append("+call cursor(\(line),\(col))")
                } else {
                    argv.append("+\(line)")
                }
            }
            argv.append("--")
            argv.append(target.path)
            return argv
        }
    }

    public static func buildOpenPaneArguments(
        socketArgs: [String],
        direction: SplitDirection,
        splitSize: String,
        session: String,
        clientName: String? = nil,
        activePane: TmuxPane?,
        editorExecutable: String,
        editorName: String,
        target: OpenTarget,
        readOnly: Bool = false
    ) -> [String] {
        let workDir = workingDirectory(for: target.path)
        let editorArgv = buildEditorArgv(
            editorExecutable: editorExecutable,
            editorName: editorName,
            target: target,
            readOnly: readOnly
        )
        let trimmedSize = splitSize.trimmingCharacters(in: .whitespacesAndNewlines)

        var args = socketArgs
        if direction == .popup {
            let size = trimmedSize.isEmpty ? "85%" : trimmedSize
            let title = URL(fileURLWithPath: target.path).lastPathComponent
            args += ["display-popup", "-E"]
            if let clientName, !clientName.isEmpty {
                args += ["-c", clientName]
            }
            args += ["-d", workDir, "-w", size, "-h", size, "-T", " \(title) "]
            args += editorArgv
        } else if let splitFlag = resolvedSplitFlag(direction: direction, activePane: activePane) {
            let paneTarget = activePane?.paneId ?? session
            args += ["split-window", splitFlag, "-t", paneTarget, "-c", workDir]
            if !trimmedSize.isEmpty {
                args += ["-l", trimmedSize]
            }
            args.append("--")
            args += editorArgv
        } else {
            args += ["new-window", "-t", session, "-c", workDir, "--"]
            args += editorArgv
        }

        return args
    }

    private static func workingDirectory(for path: String) -> String {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
            return path
        }
        return URL(fileURLWithPath: path).deletingLastPathComponent().path
    }
}
