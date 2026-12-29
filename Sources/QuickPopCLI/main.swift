import AppKit
import Foundation
import QuickPopCore

private let version = "0.1.2"

@main
struct QuickPopCLI {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let command = args.first else {
            printHelp()
            exit(0)
        }

        let subArgs = Array(args.dropFirst())

        switch command {
        case "setup":
            runSetup(args: subArgs)
        case "install":
            runInstall(args: subArgs)
        case "uninstall":
            runUninstall(args: subArgs)
        case "status":
            runStatus()
        case "doctor":
            runDoctor()
        case "open":
            runOpen(args: subArgs)
        case "config":
            runConfig(args: subArgs)
        case "logs":
            runLogs(args: subArgs)
        case "-h", "--help", "help":
            printHelp()
        case "-v", "--version", "version":
            print("quickpop \(version)")
        default:
            fputs("error: unknown command '\(command)'\n\n", stderr)
            printHelp()
            exit(1)
        }
    }

    // MARK: - Subcommands

    private static func runSetup(args: [String]) {
        let dryRun = args.contains("--dry-run")
        let skipTmux = args.contains("--no-tmux")
        let assumeYes = args.contains("--yes") || args.contains("-y")
        let useFull = args.contains("--full")

        let runner = SystemCommandRunner()
        let config = QuickPopConfig.load()
        let logger = QuickPopLogger(debugEnabled: config.debugLog)
        let tmux = TmuxController(runner: runner, config: config, logger: logger)

        print("quickpop setup")
        print("--------------")

        // Step 1: Ensure tmux OSC 8 hyperlinks are enabled
        if !skipTmux {
            let tmuxConfURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".tmux.conf")
            let existingConf = (try? String(contentsOf: tmuxConfURL, encoding: .utf8)) ?? ""
            let confHasHyperlinks = existingConf.lowercased().contains("hyperlinks")
            let serverHasHyperlinks = tmux.hasHyperlinksEnabled() ?? false

            if confHasHyperlinks && serverHasHyperlinks {
                print("[1/3] tmux OSC 8 hyperlinks already enabled.")
            } else {
                var shouldConfigure = assumeYes
                if !assumeYes && !dryRun {
                    print("[1/3] tmux strips OSC 8 hyperlinks by default.")
                    print("      Add 'set -as terminal-features \",*:hyperlinks\"' to ~/.tmux.conf? [Y/n] ", terminator: "")
                    fflush(stdout)
                    let reply = (readLine() ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    shouldConfigure = reply.isEmpty || reply == "y" || reply == "yes"
                }

                if dryRun {
                    print("[dry-run] Would ensure 'set -as terminal-features \",*:hyperlinks\"' in ~/.tmux.conf")
                } else if shouldConfigure {
                    if !confHasHyperlinks {
                        let snippet = "\n# Enable OSC 8 clickable hyperlinks (for quickpop)\nset -as terminal-features \",*:hyperlinks\"\n"
                        let updated = existingConf + snippet
                        try? updated.write(to: tmuxConfURL, atomically: true, encoding: .utf8)
                        print("      Added hyperlinks setting to ~/.tmux.conf")
                    }
                    if let tmuxBin = tmux.tmuxExecutable() {
                        let res = runner.run(
                            executable: tmuxBin,
                            arguments: tmux.socketArguments() + ["set", "-as", "terminal-features", ",*:hyperlinks"]
                        )
                        if res.succeeded {
                            print("      Applied to running tmux server (reattach client if links aren't underlined yet).")
                        }
                    }
                } else {
                    print("      Skipped ~/.tmux.conf update.")
                }
            }
        }

        // Step 2: Register core text/code UTIs natively via CoreServices (editor role)
        print("\n[2/3] Registering file handlers...")
        var installArgs: [String] = []
        if dryRun { installArgs.append("--dry-run") }
        if useFull { installArgs.append("--full") }
        runInstall(args: installArgs)

        // Step 3: Run doctor and print clickable test link
        print("\n[3/3] Checking environment...")
        runDoctor(exitOnFailure: false)

        if !dryRun {
            let samplePath = QuickPopConfig.defaultBackupURL.path
            let linkFile = FileManager.default.fileExists(atPath: samplePath) ? samplePath : "/etc/hosts"
            print("\nTry Cmd+Clicking this link right now:")
            print("  \u{001B}]8;;file://\(linkFile)\u{001B}\\Click to test quickpop (\(URL(fileURLWithPath: linkFile).lastPathComponent))\u{001B}]8;;\u{001B}\\")
        }
    }

    private static func runInstall(args: [String]) {
        var dryRun = false
        var useFullPreset = false
        var customTargets: [String] = []

        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--dry-run":
                dryRun = true
            case "--full":
                useFullPreset = true
            case "--uti", "--ext":
                if i + 1 < args.count {
                    customTargets.append(args[i + 1])
                    i += 1
                } else {
                    fputs("error: \(arg) requires a value\n", stderr)
                    exit(1)
                }
            default:
                fputs("error: unknown option '\(arg)'\n", stderr)
                exit(1)
            }
            i += 1
        }

        let runner = SystemCommandRunner()
        let registry = HandlerRegistry(runner: runner)
        let targets: [String]
        if !customTargets.isEmpty {
            targets = customTargets
        } else if useFullPreset {
            targets = HandlerRegistry.fullTargets
        } else {
            targets = HandlerRegistry.defaultTargets
        }

        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: QuickPopConfig.bundleIdentifier) == nil {
            fputs("warning: QuickPop.app (\(QuickPopConfig.bundleIdentifier)) is not yet indexed by LaunchServices.\n", stderr)
            fputs("         Run 'make install' first so /Applications/QuickPop.app is installed and registered.\n", stderr)
        }

        if !dryRun {
            print("Registering \(targets.count) UTI(s)/extension(s) with 'editor' role (macOS may prompt to confirm each change)...")
        }

        do {
            let report = try registry.install(targets: targets, dryRun: dryRun)
            let prefix = dryRun ? "[dry-run] " : ""
            print("\(prefix)Backed up \(report.backedUpCount) prior editor handler(s) to \(report.backupPath)")
            if !report.skippedAlreadySet.isEmpty {
                print("\(prefix)Already set (\(report.skippedAlreadySet.count)): \(report.skippedAlreadySet.joined(separator: ", "))")
            }
            if dryRun {
                print("\(prefix)Would register \(report.registered.count) UTI(s)/extension(s) -> \(QuickPopConfig.bundleIdentifier)")
            } else {
                print("Verified (\(report.verified.count)): \(report.verified.isEmpty ? "none" : report.verified.joined(separator: ", "))")
            }
            if !report.needsConfirmation.isEmpty {
                print("\nNeeds Finder confirmation (\(report.needsConfirmation.count)) — macOS kept an existing app on these:")
                for item in report.needsConfirmation {
                    let e = item.editorHandler ?? "(none)"
                    let a = item.allHandler ?? "(none)"
                    print("  [!!] \(item.target) (editor=\(e), all=\(a))")
                }
                print("  Fix: right-click a matching file in Finder -> Get Info -> Open with: QuickPop.app -> Change All...")
            }
            if !report.failed.isEmpty {
                print("\nFailed (\(report.failed.count)):")
                for item in report.failed {
                    print("  - \(item.target): \(item.error)")
                }
            }
        } catch {
            fputs("error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    private static func runUninstall(args: [String]) {
        let dryRun = args.contains("--dry-run")
        let runner = SystemCommandRunner()
        let registry = HandlerRegistry(runner: runner)

        do {
            let report = try registry.uninstall(dryRun: dryRun)
            if !report.backupFound {
                print("No handler backup found at \(QuickPopConfig.defaultBackupURL.path). Nothing to restore.")
                return
            }

            let prefix = dryRun ? "[dry-run] " : ""
            print("\(prefix)Restored \(report.restored.count) editor handler(s):")
            for item in report.restored {
                print("  - \(item.target) -> \(item.bundleID)")
            }
            if !report.failed.isEmpty {
                print("\nFailed to restore (\(report.failed.count)):")
                for item in report.failed {
                    print("  - \(item.target) (\(item.bundleID)): \(item.error)")
                }
            }
        } catch {
            fputs("error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    private static func runStatus() {
        let runner = SystemCommandRunner()
        let config = QuickPopConfig.load()
        let logger = QuickPopLogger(debugEnabled: config.debugLog)
        let registry = HandlerRegistry(runner: runner)
        let tmux = TmuxController(runner: runner, config: config, logger: logger)
        let nvim = NeovimController(runner: runner, config: config, logger: logger)

        print("quickpop \(version)")
        print("Config: \(QuickPopConfig.defaultConfigURL.path) (\(FileManager.default.fileExists(atPath: QuickPopConfig.defaultConfigURL.path) ? "present" : "defaults"))")
        print("Backup: \(QuickPopConfig.defaultBackupURL.path) (\(FileManager.default.fileExists(atPath: QuickPopConfig.defaultBackupURL.path) ? "present" : "none"))")

        let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: QuickPopConfig.bundleIdentifier)
        print("App:    \(appURL?.path ?? "not registered with LaunchServices")")

        print("\nSample UTI handlers (editor / all role):")
        for uti in HandlerRegistry.defaultTargets {
            let editorHandler = registry.currentEditorHandler(for: uti) ?? "(none)"
            let allHandler = registry.currentAllHandler(for: uti) ?? "(none)"
            let label = uti.padding(toLength: 30, withPad: " ", startingAt: 0)
            if editorHandler.caseInsensitiveCompare(allHandler) == .orderedSame {
                print("  \(label) -> \(editorHandler)")
            } else {
                print("  \(label) -> editor=\(editorHandler)  all=\(allHandler)")
            }
        }

        print("\nActive tmux state:")
        if let client = tmux.mostRecentClient() {
            print("  Client: \(client.name) (session=\(client.session), term=\(client.termName), pid=\(client.pid))")
            let panes = tmux.listPanes(session: client.session, scope: config.reuseNvim)
            if let instance = nvim.findReusableInstance(in: panes) {
                print("  Neovim: reusable pane \(instance.pane.paneId) (pid=\(instance.pid), socket=\(instance.socketPath))")
            } else {
                print("  Neovim: no running nvim pane in \(config.reuseNvim.rawValue) scope (will open new \(config.splitDirection.rawValue) split)")
            }
        } else {
            print("  No attached tmux clients (will use fallback_app=\(config.fallbackApp))")
        }
    }

    private static func runDoctor(exitOnFailure: Bool = true) {
        let runner = SystemCommandRunner()
        let config = QuickPopConfig.load()
        let logger = QuickPopLogger(debugEnabled: config.debugLog)
        let tmux = TmuxController(runner: runner, config: config, logger: logger)
        let nvim = NeovimController(runner: runner, config: config, logger: logger)
        let fallback = FallbackOpener(runner: runner, config: config, logger: logger)

        var ok = true
        func check(_ label: String, _ passed: Bool, _ detail: String) {
            let mark = passed ? "[OK]" : "[!!]"
            print("\(mark) \(label): \(detail)")
            if !passed { ok = false }
        }

        let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: QuickPopConfig.bundleIdentifier)
        check("QuickPop.app", appURL != nil, appURL?.path ?? "Not found by LaunchServices (run 'make install')")

        check("handlers API", true, "native macOS CoreServices (no duti required)")

        let tmuxPath = tmux.tmuxExecutable()
        check("tmux", tmuxPath != nil, tmuxPath ?? "Not found")

        let editorPath = runner.findExecutable(named: config.editor, override: config.editor == "nvim" ? config.nvimBin : nil)
        check("editor (\(config.editor))", editorPath != nil, editorPath ?? "Not found")

        let clients = tmux.listAttachedClients()
        if let top = TmuxController.selectMostRecentClient(clients) {
            check("tmux client", true, "\(clients.count) attached; most recent = \(top.name) (session \(top.session))")
            if let hyperlinks = tmux.hasHyperlinksEnabled() {
                if hyperlinks {
                    check("tmux hyperlinks", true, "OSC 8 hyperlinks enabled in terminal-features")
                } else {
                    print("[!!] tmux hyperlinks: disabled — tmux strips OSC 8 hyperlinks by default!")
                    print("     Add to ~/.tmux.conf:  set -as terminal-features \",*:hyperlinks\"")
                    print("     Then restart tmux (or run: tmux set -as terminal-features \",*:hyperlinks\")")
                    ok = false
                }
            }
            let terminal = TerminalResolver(runner: runner, config: config, logger: logger).resolveTerminal(for: top)
            check("terminal", terminal != nil, terminal.map { "\($0.displayName) (\($0.bundleIdentifier ?? "pid \($0.processIdentifier ?? 0)"))" } ?? "Could not auto-detect")
            let panes = tmux.listPanes(session: top.session, scope: config.reuseNvim)
            if let inst = nvim.findReusableInstance(in: panes) {
                check("nvim socket", true, "Pane \(inst.pane.paneId) -> \(inst.socketPath)")
            } else {
                print("[--] nvim socket: none active in \(config.reuseNvim.rawValue) scope (new splits will be used)")
            }
        } else {
            print("[--] tmux client: none attached right now")
        }

        let sampleTarget = OpenTarget(path: "/tmp/sample.txt", rawInput: "/tmp/sample.txt")
        let fb = fallback.resolveFallbackBundleID(for: sampleTarget)
        check("fallback app", fb != nil || config.fallbackApp == "none", fb ?? "none")

        if !ok && exitOnFailure {
            exit(1)
        }
    }

    private static func runOpen(args: [String]) {
        var dryRun = false
        var targets: [String] = []

        for arg in args {
            if arg == "--dry-run" {
                dryRun = true
            } else {
                targets.append(arg)
            }
        }

        guard !targets.isEmpty else {
            fputs("error: usage: quickpop open [--dry-run] <file-or-url>...\n", stderr)
            exit(1)
        }

        let config = QuickPopConfig.load()
        let logger = QuickPopLogger(debugEnabled: config.debugLog)
        let router = Router(config: config, logger: logger)
        let cwd = FileManager.default.currentDirectoryPath

        var exitCode: Int32 = 0
        var terminalToFocus: TerminalTarget?

        for raw in targets {
            guard let parsed = TargetParser.parse(raw: raw, baseDirectory: cwd) else {
                fputs("error: unable to parse target '\(raw)'\n", stderr)
                exitCode = 1
                continue
            }

            let outcome = router.route(target: parsed, dryRun: dryRun)
            print(outcome.summary)
            if case .failed = outcome {
                exitCode = 1
            }
            if !dryRun, let term = outcome.terminalToFocus {
                terminalToFocus = term
            }
        }

        if let terminal = terminalToFocus {
            // Focus on main thread before exiting
            MainActor.assumeIsolated {
                _ = TerminalResolver.activate(terminal)
            }
        }

        exit(exitCode)
    }

    private static func runConfig(args: [String]) {
        let action = args.first ?? "path"
        let url = QuickPopConfig.defaultConfigURL

        switch action {
        case "path":
            print(url.path)
        case "show":
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                print(text)
            } else {
                print("# No config file at \(url.path); using defaults:\n")
                print(QuickPopConfig.defaultTOMLTemplate)
            }
        case "init":
            if FileManager.default.fileExists(atPath: url.path) {
                print("Config already exists at \(url.path)")
                return
            }
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try QuickPopConfig.defaultTOMLTemplate.write(to: url, atomically: true, encoding: .utf8)
                print("Created default config at \(url.path)")
            } catch {
                fputs("error: could not write config: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        default:
            fputs("error: usage: quickpop config [path|show|init]\n", stderr)
            exit(1)
        }
    }

    private static func runLogs(args: [String]) {
        var count = 50
        if let idx = args.firstIndex(of: "--lines"), idx + 1 < args.count, let n = Int(args[idx + 1]), n > 0 {
            count = n
        }
        if let recent = QuickPopLogger.readRecentLines(count: count) {
            print(recent)
        } else {
            print("No log file at \(QuickPopLogger.defaultLogFileURL.path). Enable debug_log = true in config.toml.")
        }
    }

    private static func printHelp() {
        print("""
        quickpop \(version) — open clicked macOS file:// links in your active tmux + Neovim session

        USAGE:
          quickpop <command> [options]

        COMMANDS:
          setup [--yes] [--no-tmux] [--full]          Guided one-step setup (tmux hyperlinks + file handlers + doctor)
          install [--dry-run] [--full] [--uti <uti>]  Register core text/code UTIs (editor role) with backup
          uninstall [--dry-run]                       Restore previously backed-up editor handlers
          status                                      Show current UTI handlers and active tmux/nvim target
          doctor                                      Verify QuickPop.app, tmux, hyperlinks, nvim, and fallback setup
          open [--dry-run] <file-or-url>...           Open file(s) using quickpop's tmux/nvim/fallback router
          config [path|show|init]                     Inspect or initialize ~/.config/quickpop/config.toml
          logs [--lines N]                            Show recent log lines from ~/Library/Logs/quickpop.log
          --version                                   Print version
          --help                                      Show this help
        """)
    }
}
