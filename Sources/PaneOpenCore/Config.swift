import Foundation

public enum ReuseNvimScope: String, Sendable, Equatable, CaseIterable {
    case window
    case session
    case never
}

public enum SplitDirection: String, Sendable, Equatable, CaseIterable {
    case horizontal
    case vertical
    case auto
    case window
    case popup
}

public struct PaneOpenConfig: Sendable, Equatable {
    public static let bundleIdentifier = "dev.paneopen.PaneOpen"

    public var reuseNvim: ReuseNvimScope
    public var splitDirection: SplitDirection
    public var splitSize: String
    public var editor: String
    public var readOnly: Bool
    public var tmuxSocket: String
    public var tmuxBin: String
    public var nvimBin: String
    public var focusTerminal: Bool
    public var terminalApp: String
    public var fallbackApp: String
    public var debugLog: Bool

    public init(
        reuseNvim: ReuseNvimScope = .window,
        splitDirection: SplitDirection = .popup,
        splitSize: String = "",
        editor: String = "nvim",
        readOnly: Bool = false,
        tmuxSocket: String = "",
        tmuxBin: String = "",
        nvimBin: String = "",
        focusTerminal: Bool = true,
        terminalApp: String = "",
        fallbackApp: String = "auto",
        debugLog: Bool = false
    ) {
        self.reuseNvim = reuseNvim
        self.splitDirection = splitDirection
        self.splitSize = splitSize
        self.editor = editor
        self.readOnly = readOnly
        self.tmuxSocket = tmuxSocket
        self.tmuxBin = tmuxBin
        self.nvimBin = nvimBin
        self.focusTerminal = focusTerminal
        self.terminalApp = terminalApp
        self.fallbackApp = fallbackApp
        self.debugLog = debugLog
    }

    public static var configDirectoryURL: URL {
        if let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"], !xdg.isEmpty {
            return URL(fileURLWithPath: xdg).appendingPathComponent("paneopen", isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/paneopen", isDirectory: true)
    }

    public static var defaultConfigURL: URL {
        configDirectoryURL.appendingPathComponent("config.toml")
    }

    public static var defaultBackupURL: URL {
        configDirectoryURL.appendingPathComponent("backup-handlers.json")
    }

    public static func load(from url: URL = defaultConfigURL) -> PaneOpenConfig {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            return PaneOpenConfig()
        }
        return parse(toml: content)
    }

    public static func parse(toml: String) -> PaneOpenConfig {
        var config = PaneOpenConfig()

        for rawLine in toml.split(whereSeparator: \.isNewline) {
            let line = stripComment(String(rawLine)).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("[") {
                continue
            }

            guard let eqIdx = line.firstIndex(of: "=") else {
                continue
            }

            let key = line[..<eqIdx].trimmingCharacters(in: .whitespacesAndNewlines)
            let rawValue = line[line.index(after: eqIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = unquote(rawValue)

            switch key {
            case "reuse_nvim":
                if let parsed = ReuseNvimScope(rawValue: value.lowercased()) {
                    config.reuseNvim = parsed
                }
            case "split_direction":
                if let parsed = SplitDirection(rawValue: value.lowercased()) {
                    config.splitDirection = parsed
                }
            case "split_size":
                config.splitSize = value
            case "editor":
                if !value.isEmpty {
                    config.editor = value
                }
            case "read_only":
                if let parsed = parseBool(value) {
                    config.readOnly = parsed
                }
            case "tmux_socket":
                config.tmuxSocket = value
            case "tmux_bin":
                config.tmuxBin = value
            case "nvim_bin":
                config.nvimBin = value
            case "focus_terminal":
                if let parsed = parseBool(value) {
                    config.focusTerminal = parsed
                }
            case "terminal_app":
                config.terminalApp = value
            case "fallback_app":
                if !value.isEmpty {
                    config.fallbackApp = value
                }
            case "debug_log":
                if let parsed = parseBool(value) {
                    config.debugLog = parsed
                }
            default:
                continue
            }
        }

        return config
    }

    public static var defaultTOMLTemplate: String {
        """
        # paneopen configuration (~/.config/paneopen/config.toml)

        # Where to look for an existing Neovim pane before opening a new split:
        #   "window"  - active tmux window (default)
        #   "session" - any window in the active tmux session
        #   "never"   - always open a new split
        reuse_nvim = "window"

        # How to open a new pane when no Neovim pane is reused:
        #   "popup"      - floating centered tmux popup (default; closes on :q, never resizes panes)
        #   "horizontal" - side-by-side split (tmux split-window -h)
        #   "vertical"   - top/bottom split (tmux split-window -v)
        #   "auto"       - horizontal on wide panes, vertical on narrow panes
        #   "window"     - new tmux window
        split_direction = "popup"

        # Optional tmux split/popup size (e.g. "50%", "85%", "80").
        # Empty = tmux default (or "85%" for popup).
        split_size = ""

        # Terminal editor to launch in new splits ("nvim", "vim", "hx", or full path).
        # Existing-pane RPC reuse applies when editor is "nvim".
        editor = "nvim"

        # Optional peek mode: open new splits read-only (passes -R to nvim/vim)
        read_only = false

        # Re-focus the owning terminal app (Ghostty, iTerm2, Alacritty, WezTerm, Kitty)
        focus_terminal = true

        # Optional terminal override (bundle ID like "com.mitchellh.ghostty" or app name).
        # Empty = auto-detect from tmux client process ancestry.
        terminal_app = ""

        # Fallback app when no tmux session is attached:
        #   "auto"          - previous UTI handler from backup, then Zed / VS Code / TextEdit
        #   "dev.zed.Zed"   - explicit bundle ID
        #   "none"          - do nothing
        fallback_app = "auto"

        # Optional custom tmux socket name (-L) or full socket path (-S)
        tmux_socket = ""

        # Optional explicit binary overrides (auto-discovered from Homebrew/PATH if empty)
        tmux_bin = ""
        nvim_bin = ""

        # Write detailed routing diagnostics to ~/Library/Logs/paneopen.log
        debug_log = false
        """
    }

    private static func stripComment(_ line: String) -> String {
        var inDouble = false
        var inSingle = false
        var escaped = false
        var result = ""

        for ch in line {
            if escaped {
                result.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && inDouble {
                result.append(ch)
                escaped = true
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
                result.append(ch)
                continue
            }
            if ch == "'" && !inDouble {
                inSingle.toggle()
                result.append(ch)
                continue
            }
            if ch == "#" && !inDouble && !inSingle {
                break
            }
            result.append(ch)
        }
        return result
    }

    private static func unquote(_ value: String) -> String {
        if value.count >= 2 {
            if value.hasPrefix("\"") && value.hasSuffix("\"") {
                let inner = String(value.dropFirst().dropLast())
                return inner
                    .replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\\\", with: "\\")
            }
            if value.hasPrefix("'") && value.hasSuffix("'") {
                return String(value.dropFirst().dropLast())
            }
        }
        return value
    }

    private static func parseBool(_ value: String) -> Bool? {
        switch value.lowercased() {
        case "true", "yes", "1":
            return true
        case "false", "no", "0":
            return false
        default:
            return nil
        }
    }
}
