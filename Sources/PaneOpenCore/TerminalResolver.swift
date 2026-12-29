import AppKit
import Foundation

public struct TerminalTarget: Sendable, Equatable {
    public let bundleIdentifier: String?
    public let processIdentifier: pid_t?
    public let displayName: String

    public init(bundleIdentifier: String?, processIdentifier: pid_t?, displayName: String) {
        self.bundleIdentifier = bundleIdentifier
        self.processIdentifier = processIdentifier
        self.displayName = displayName
    }
}

public struct TerminalResolver: Sendable {
    public let runner: CommandRunning
    public let config: PaneOpenConfig
    public let logger: PaneOpenLogger

    public static let knownTermNameBundleIDs: [(substring: String, bundleID: String, name: String)] = [
        ("ghostty", "com.mitchellh.ghostty", "Ghostty"),
        ("kitty", "net.kovidgoyal.kitty", "kitty"),
        ("wezterm", "com.github.wez.wezterm", "WezTerm"),
        ("alacritty", "org.alacritty", "Alacritty"),
        ("iterm", "com.googlecode.iterm2", "iTerm2"),
        ("warp", "dev.warp.Warp-Stable", "Warp"),
        ("rio", "com.raphaelamorim.rio", "Rio"),
    ]

    public static let knownTerminalBundleIDs: [String] = [
        "com.mitchellh.ghostty",
        "com.googlecode.iterm2",
        "org.alacritty",
        "com.github.wez.wezterm",
        "net.kovidgoyal.kitty",
        "dev.warp.Warp-Stable",
        "com.apple.Terminal",
    ]

    public init(runner: CommandRunning, config: PaneOpenConfig, logger: PaneOpenLogger) {
        self.runner = runner
        self.config = config
        self.logger = logger
    }

    public func resolveTerminal(for client: TmuxClient) -> TerminalTarget? {
        // 1. Explicit user config override
        let override = config.terminalApp.trimmingCharacters(in: .whitespacesAndNewlines)
        if !override.isEmpty {
            return TerminalTarget(bundleIdentifier: override, processIdentifier: nil, displayName: override)
        }

        // 2. Walk ancestor PIDs from tmux client_pid to find the owning GUI terminal app
        let res = runner.run(executable: "/bin/ps", arguments: ["-eo", "pid=,ppid=,comm="])
        if res.succeeded {
            let table = NeovimController.parseProcessTable(res.stdout)
            let ancestorPids = Self.ancestorChain(startingAt: client.pid, processTable: table)
            let runningApps = NSWorkspace.shared.runningApplications
            let appByPid = Dictionary(uniqueKeysWithValues: runningApps.map { ($0.processIdentifier, $0) })

            for pid in ancestorPids {
                if let app = appByPid[pid], app.activationPolicy == .regular {
                    let name = app.localizedName ?? app.bundleIdentifier ?? "Terminal"
                    logger.debug("Resolved terminal via PID ancestry: \(name) (\(app.bundleIdentifier ?? "unknown")) pid=\(pid)")
                    return TerminalTarget(
                        bundleIdentifier: app.bundleIdentifier,
                        processIdentifier: pid,
                        displayName: name
                    )
                }
            }
        }

        // 3. Fallback to tmux client_termname mapping
        if let mapped = Self.bundleID(forTermName: client.termName) {
            logger.debug("Resolved terminal via client_termname '\(client.termName)': \(mapped.bundleID)")
            return TerminalTarget(
                bundleIdentifier: mapped.bundleID,
                processIdentifier: nil,
                displayName: mapped.name
            )
        }

        return nil
    }

    public static func ancestorChain(
        startingAt pid: Int32,
        processTable: [NeovimController.ProcessEntry]
    ) -> [Int32] {
        let byPid = Dictionary(uniqueKeysWithValues: processTable.map { ($0.pid, $0) })
        var chain: [Int32] = []
        var visited = Set<Int32>()
        var current = pid

        while current > 1 && visited.insert(current).inserted {
            chain.append(current)
            guard let entry = byPid[current] else { break }
            current = entry.ppid
        }
        return chain
    }

    public static func bundleID(forTermName termName: String) -> (bundleID: String, name: String)? {
        let lower = termName.lowercased()
        for item in knownTermNameBundleIDs where lower.contains(item.substring) {
            return (item.bundleID, item.name)
        }
        return nil
    }

    @MainActor
    @discardableResult
    public static func activate(_ target: TerminalTarget) -> Bool {
        if let pid = target.processIdentifier,
           let app = NSRunningApplication(processIdentifier: pid) {
            return app.activate(options: [.activateIgnoringOtherApps])
        }

        if let bundleID = target.bundleIdentifier {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
                return app.activate(options: [.activateIgnoringOtherApps])
            }
            // Match by localized name if user configured e.g. "Ghostty"
            if let app = NSWorkspace.shared.runningApplications.first(where: {
                $0.localizedName?.caseInsensitiveCompare(bundleID) == .orderedSame
            }) {
                return app.activate(options: [.activateIgnoringOtherApps])
            }
        }

        return false
    }
}
