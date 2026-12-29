import Foundation

public struct NeovimInstance: Sendable, Equatable {
    public let pane: TmuxPane
    public let pid: Int32
    public let socketPath: String

    public init(pane: TmuxPane, pid: Int32, socketPath: String) {
        self.pane = pane
        self.pid = pid
        self.socketPath = socketPath
    }
}

public struct NeovimController: Sendable {
    public let runner: CommandRunning
    public let config: PaneOpenConfig
    public let logger: PaneOpenLogger

    public init(runner: CommandRunning, config: PaneOpenConfig, logger: PaneOpenLogger) {
        self.runner = runner
        self.config = config
        self.logger = logger
    }

    public func nvimExecutable() -> String? {
        runner.findExecutable(named: "nvim", override: config.nvimBin)
    }

    public func findReusableInstance(in panes: [TmuxPane]) -> NeovimInstance? {
        guard !panes.isEmpty else { return nil }

        // Prefer active window panes first, then active pane, then remaining panes.
        let ordered = panes.sorted { lhs, rhs in
            if lhs.isWindowActive != rhs.isWindowActive {
                return lhs.isWindowActive && !rhs.isWindowActive
            }
            if lhs.isActive != rhs.isActive {
                return lhs.isActive && !rhs.isActive
            }
            return lhs.paneId < rhs.paneId
        }

        let processTable = loadProcessTable()

        for pane in ordered {
            let candidatePids = Self.findNeovimPids(for: pane, processTable: processTable)
            for nvimPid in candidatePids {
                if let socket = findSocket(forPid: nvimPid) {
                    logger.debug("Found Neovim instance pid=\(nvimPid) pane=\(pane.paneId) socket=\(socket)")
                    return NeovimInstance(pane: pane, pid: nvimPid, socketPath: socket)
                }
            }
        }

        return nil
    }

    public func open(target: OpenTarget, in instance: NeovimInstance) -> Bool {
        guard let nvim = nvimExecutable() else {
            logger.error("nvim executable not found for remote RPC")
            return false
        }

        // 1. Open file via native Neovim --server --remote (uses :drop semantics)
        let openResult = runner.run(
            executable: nvim,
            arguments: ["--server", instance.socketPath, "--remote", target.path]
        )
        guard openResult.succeeded else {
            logger.error("nvim --remote failed (code \(openResult.exitCode)): \(openResult.stderr)")
            return false
        }

        // 2. Jump to target line/column if specified
        if let line = target.line {
            let col = target.column ?? 1
            // Ensure we leave Insert/Terminal/Visual mode safely before positioning cursor
            _ = runner.run(
                executable: nvim,
                arguments: ["--server", instance.socketPath, "--remote-send", "<C-\\><C-n>"]
            )
            let exprResult = runner.run(
                executable: nvim,
                arguments: ["--server", instance.socketPath, "--remote-expr", "cursor(\(line),\(col))"]
            )
            if exprResult.succeeded {
                _ = runner.run(
                    executable: nvim,
                    arguments: ["--server", instance.socketPath, "--remote-send", "zz"]
                )
            } else {
                // Fallback remote-send if remote-expr fails
                _ = runner.run(
                    executable: nvim,
                    arguments: ["--server", instance.socketPath, "--remote-send", ":\(line)<CR>zz"]
                )
            }
        }

        return true
    }

    // MARK: - Process Tree & Socket Discovery

    public struct ProcessEntry: Sendable, Equatable {
        public let pid: Int32
        public let ppid: Int32
        public let command: String

        public init(pid: Int32, ppid: Int32, command: String) {
            self.pid = pid
            self.ppid = ppid
            self.command = command
        }
    }

    public func loadProcessTable() -> [ProcessEntry] {
        let res = runner.run(executable: "/bin/ps", arguments: ["-eo", "pid=,ppid=,comm="])
        guard res.succeeded else { return [] }
        return Self.parseProcessTable(res.stdout)
    }

    public static func parseProcessTable(_ output: String) -> [ProcessEntry] {
        var entries: [ProcessEntry] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count == 3,
                  let pid = Int32(parts[0]),
                  let ppid = Int32(parts[1]) else {
                continue
            }
            entries.append(ProcessEntry(pid: pid, ppid: ppid, command: String(parts[2])))
        }
        return entries
    }

    public static func findNeovimPids(for pane: TmuxPane, processTable: [ProcessEntry]) -> [Int32] {
        var childrenByParent: [Int32: [ProcessEntry]] = [:]
        var entryByPid: [Int32: ProcessEntry] = [:]
        for entry in processTable {
            childrenByParent[entry.ppid, default: []].append(entry)
            entryByPid[entry.pid] = entry
        }

        var results: [Int32] = []
        var visited = Set<Int32>()
        var queue: [Int32] = [pane.pid]

        while !queue.isEmpty {
            let current = queue.removeFirst()
            guard visited.insert(current).inserted else { continue }

            if let entry = entryByPid[current], isNeovimCommand(entry.command) {
                results.append(entry.pid)
            }
            for child in childrenByParent[current] ?? [] {
                queue.append(child.pid)
            }
        }

        if results.isEmpty && isNeovimCommand(pane.currentCommand) {
            results.append(pane.pid)
        }

        return results
    }

    public static func isNeovimCommand(_ command: String) -> Bool {
        let base = URL(fileURLWithPath: command).lastPathComponent.lowercased()
        return base == "nvim" || base == "nvim-bin"
    }

    public func findSocket(forPid pid: Int32) -> String? {
        // Method 1: Fast scan of standard Neovim socket directories
        if let scanned = scanStandardSocketDirs(forPid: pid) {
            return scanned
        }

        // Method 2: Fallback to lsof to catch custom --listen paths
        let lsofPath = runner.findExecutable(named: "lsof", override: nil) ?? "/usr/sbin/lsof"
        let res = runner.run(executable: lsofPath, arguments: ["-Fn", "-a", "-U", "-p", String(pid)])
        guard res.succeeded else { return nil }
        return Self.parseLsofUnixSockets(res.stdout).first
    }

    public static func parseLsofUnixSockets(_ output: String) -> [String] {
        var sockets: [String] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            guard rawLine.hasPrefix("n") else { continue }
            var path = String(rawLine.dropFirst())
            // lsof may append " type=STREAM" or " ->0x..."
            if let spaceIdx = path.firstIndex(of: " ") {
                path = String(path[..<spaceIdx])
            }
            guard path.hasPrefix("/") else { continue }
            if path.contains("nvim") || path.hasSuffix(".sock") || path.hasSuffix(".socket") {
                sockets.append(path)
            }
        }
        return sockets
    }

    private func scanStandardSocketDirs(forPid pid: Int32) -> String? {
        let fm = FileManager.default
        let user = NSUserName()
        let prefix = "nvim.\(pid)."

        var roots: [URL] = []
        let tmpDir = NSTemporaryDirectory()
        if !tmpDir.isEmpty {
            roots.append(URL(fileURLWithPath: tmpDir).appendingPathComponent("nvim.\(user)"))
            roots.append(URL(fileURLWithPath: tmpDir))
        }
        roots.append(URL(fileURLWithPath: "/tmp/nvim.\(user)"))
        if let xdg = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"], !xdg.isEmpty {
            roots.append(URL(fileURLWithPath: xdg))
        }

        var seenRoots = Set<String>()
        for root in roots {
            let stdPath = root.standardizedFileURL.path
            guard seenRoots.insert(stdPath).inserted,
                  fm.fileExists(atPath: stdPath) else {
                continue
            }
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.fileResourceTypeKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for case let fileURL as URL in enumerator {
                if fileURL.lastPathComponent.hasPrefix(prefix) {
                    if let values = try? fileURL.resourceValues(forKeys: [.fileResourceTypeKey]),
                       values.fileResourceType == .socket {
                        return fileURL.path
                    }
                }
            }
        }
        return nil
    }
}
