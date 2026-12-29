import Foundation

public enum RouteOutcome: Sendable, Equatable {
    case reusedNeovim(paneId: String, socketPath: String, target: OpenTarget, terminal: TerminalTarget?)
    case openedSplit(session: String, target: OpenTarget, terminal: TerminalTarget?)
    case openedFallback(bundleID: String, target: OpenTarget)
    case dryRun(description: String, target: OpenTarget)
    case failed(reason: String)

    public var terminalToFocus: TerminalTarget? {
        switch self {
        case let .reusedNeovim(_, _, _, terminal),
             let .openedSplit(_, _, terminal):
            return terminal
        default:
            return nil
        }
    }

    public var summary: String {
        switch self {
        case let .reusedNeovim(paneId, socketPath, target, _):
            return "Reused Neovim pane \(paneId) (\(socketPath)) for \(target.locationDescription)"
        case let .openedSplit(session, target, _):
            return "Opened new tmux pane in session '\(session)' for \(target.locationDescription)"
        case let .openedFallback(bundleID, target):
            return "Opened fallback app '\(bundleID)' for \(target.locationDescription)"
        case let .dryRun(description, _):
            return "[dry-run] \(description)"
        case let .failed(reason):
            return "Failed: \(reason)"
        }
    }
}

public struct Router: Sendable {
    public let config: PaneOpenConfig
    public let runner: CommandRunning
    public let logger: PaneOpenLogger
    public let backupURL: URL

    public init(
        config: PaneOpenConfig = PaneOpenConfig.load(),
        runner: CommandRunning = SystemCommandRunner(),
        logger: PaneOpenLogger? = nil,
        backupURL: URL = PaneOpenConfig.defaultBackupURL
    ) {
        self.config = config
        self.runner = runner
        self.logger = logger ?? PaneOpenLogger(debugEnabled: config.debugLog)
        self.backupURL = backupURL
    }

    public func route(
        target: OpenTarget,
        dryRun: Bool = false
    ) -> RouteOutcome {
        logger.info("Routing target: path=\(target.path) line=\(target.line.map(String.init) ?? "nil") col=\(target.column.map(String.init) ?? "nil") raw=\(target.rawInput)")

        let tmux = TmuxController(runner: runner, config: config, logger: logger)
        let nvim = NeovimController(runner: runner, config: config, logger: logger)
        let terminalResolver = TerminalResolver(runner: runner, config: config, logger: logger)
        let fallback = FallbackOpener(runner: runner, config: config, logger: logger, backupURL: backupURL)

        // 1. Check for an active attached tmux client
        if let client = tmux.mostRecentClient() {
            logger.debug("Selected tmux client: \(client.name) session=\(client.session) activity=\(client.activity) term=\(client.termName)")
            let terminal = config.focusTerminal ? terminalResolver.resolveTerminal(for: client) : nil
            let panes = tmux.listPanes(session: client.session, scope: config.reuseNvim)
            let activePane = panes.first(where: { $0.isWindowActive && $0.isActive }) ?? panes.first

            let editorBaseName = URL(fileURLWithPath: config.editor).lastPathComponent.lowercased()

            // 2. Reuse existing Neovim pane via native RPC if configured and available
            if config.reuseNvim != .never && editorBaseName == "nvim" {
                if let instance = nvim.findReusableInstance(in: panes) {
                    if dryRun {
                        return .dryRun(
                            description: "Would reuse Neovim pane \(instance.pane.paneId) via \(instance.socketPath) for \(target.locationDescription)",
                            target: target
                        )
                    }
                    if nvim.open(target: target, in: instance) {
                        _ = tmux.focusPane(instance.pane)
                        return .reusedNeovim(
                            paneId: instance.pane.paneId,
                            socketPath: instance.socketPath,
                            target: target,
                            terminal: terminal
                        )
                    }
                    logger.debug("Neovim RPC reuse failed; falling back to new tmux split")
                }
            }

            // 3. Open editor in a new tmux split / window
            let editorOverride = editorBaseName == "nvim" && !config.nvimBin.isEmpty ? config.nvimBin : nil
            guard let editorExec = runner.findExecutable(named: config.editor, override: editorOverride) else {
                logger.error("Editor executable '\(config.editor)' not found; trying fallback")
                return runFallback(fallback, target: target, dryRun: dryRun)
            }

            if dryRun {
                let args = TmuxController.buildOpenPaneArguments(
                    socketArgs: tmux.socketArguments(),
                    direction: config.splitDirection,
                    splitSize: config.splitSize,
                    session: client.session,
                    clientName: client.name,
                    activePane: activePane,
                    editorExecutable: editorExec,
                    editorName: config.editor,
                    target: target,
                    readOnly: config.readOnly
                )
                return .dryRun(
                    description: "Would run: tmux \(args.joined(separator: " "))",
                    target: target
                )
            }

            let splitResult = tmux.openInNewPane(
                target: target,
                client: client,
                activePane: activePane,
                editorExecutable: editorExec,
                editorName: config.editor
            )
            if splitResult.succeeded {
                return .openedSplit(session: client.session, target: target, terminal: terminal)
            }

            logger.error("tmux split-window failed (code \(splitResult.exitCode)): \(splitResult.stderr)")
        } else {
            logger.debug("No attached tmux client found; using fallback")
        }

        // 4. Fallback when no tmux session is attached (or tmux failed)
        return runFallback(fallback, target: target, dryRun: dryRun)
    }

    private func runFallback(
        _ fallback: FallbackOpener,
        target: OpenTarget,
        dryRun: Bool
    ) -> RouteOutcome {
        if dryRun {
            if let bundleID = fallback.resolveFallbackBundleID(for: target) {
                return .dryRun(
                    description: "Would open fallback app '\(bundleID)' for \(target.locationDescription)",
                    target: target
                )
            }
            return .dryRun(description: "No tmux client and no fallback app available", target: target)
        }

        let res = fallback.open(target)
        if res.succeeded, let app = res.appName {
            return .openedFallback(bundleID: app, target: target)
        }
        return .failed(reason: "No attached tmux session and fallback failed for \(target.path)")
    }
}
