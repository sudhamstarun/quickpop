import Testing
@testable import PaneOpenCore

@Suite("Config")
struct ConfigTests {
    @Test func defaultConfigValues() {
        let config = PaneOpenConfig()
        #expect(config.reuseNvim == .window)
        #expect(config.splitDirection == .horizontal)
        #expect(config.editor == "nvim")
        #expect(config.focusTerminal == true)
        #expect(config.fallbackApp == "auto")
        #expect(config.debugLog == false)
    }

    @Test func parseTOMLWithCommentsAndQuotes() {
        let toml = """
        # Comment line
        reuse_nvim = "session" # inline comment
        split_direction = 'auto'
        split_size = "45%"
        editor = "hx"
        read_only = true
        focus_terminal = false
        terminal_app = "com.mitchellh.ghostty"
        fallback_app = "dev.zed.Zed"
        tmux_socket = "/tmp/custom.sock"
        debug_log = true
        """
        let config = PaneOpenConfig.parse(toml: toml)
        #expect(config.reuseNvim == .session)
        #expect(config.splitDirection == .auto)
        #expect(config.splitSize == "45%")
        #expect(config.editor == "hx")
        #expect(config.readOnly == true)
        #expect(config.focusTerminal == false)
        #expect(config.terminalApp == "com.mitchellh.ghostty")
        #expect(config.fallbackApp == "dev.zed.Zed")
        #expect(config.tmuxSocket == "/tmp/custom.sock")
        #expect(config.debugLog == true)
    }

    @Test func invalidEnumFallsBackToDefault() {
        let toml = """
        reuse_nvim = "bogus"
        split_direction = "diagonal"
        """
        let config = PaneOpenConfig.parse(toml: toml)
        #expect(config.reuseNvim == .window)
        #expect(config.splitDirection == .horizontal)
    }
}
