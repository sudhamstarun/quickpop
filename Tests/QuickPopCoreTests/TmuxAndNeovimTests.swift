import Testing
@testable import QuickPopCore

@Suite("Tmux and Neovim")
struct TmuxAndNeovimTests {
    @Test func selectMostRecentClient() {
        let output = """
        /dev/ttys005\t1798476058\t9\t1001\txterm-ghostty
        /dev/ttys004\t1798537375\t9\t1002\txterm-ghostty
        /dev/ttys001\t1798400000\t16\t1003\txterm-256color
        """
        let clients = TmuxController.parseClients(output)
        #expect(clients.count == 3)

        let recent = TmuxController.selectMostRecentClient(clients)
        #expect(recent?.name == "/dev/ttys004")
        #expect(recent?.session == "9")
        #expect(recent?.pid == 1002)
    }

    @Test func parsePanesAndAutoSplitDirection() {
        let output = """
        9\t1\t%1\t32311\tagy\t0\t1\t120\t40\t/Users/dev
        9\t1\t%2\t42030\tzsh\t1\t1\t140\t40\t/Users/dev/project
        """
        let panes = TmuxController.parsePanes(output)
        #expect(panes.count == 2)
        #expect(panes[1].paneId == "%2")
        #expect(panes[1].isActive == true)
        #expect(TmuxController.resolvedSplitFlag(direction: .auto, activePane: panes[1]) == "-h")

        let narrowPane = TmuxPane(
            session: "9", windowIndex: "1", paneId: "%3", pid: 100,
            currentCommand: "zsh", isActive: true, isWindowActive: true,
            width: 70, height: 50, currentPath: "/tmp"
        )
        #expect(TmuxController.resolvedSplitFlag(direction: .auto, activePane: narrowPane) == "-v")
    }

    @Test func buildEditorArgvHandlesSpecialCharactersAndLeadingDash() {
        let target = OpenTarget(
            path: "/tmp/my dir/-weird'file$(rm).swift",
            line: 42,
            column: 7,
            rawInput: "/tmp/my dir/-weird'file$(rm).swift:42:7"
        )
        let nvimArgv = TmuxController.buildEditorArgv(
            editorExecutable: "/opt/homebrew/bin/nvim",
            editorName: "nvim",
            target: target
        )
        #expect(nvimArgv == [
            "/opt/homebrew/bin/nvim",
            "+call cursor(42,7)",
            "--",
            "/tmp/my dir/-weird'file$(rm).swift",
        ])

        let hxArgv = TmuxController.buildEditorArgv(
            editorExecutable: "/opt/homebrew/bin/hx",
            editorName: "hx",
            target: target
        )
        #expect(hxArgv == [
            "/opt/homebrew/bin/hx",
            "/tmp/my dir/-weird'file$(rm).swift:42:7",
        ])

        let readOnlyArgv = TmuxController.buildEditorArgv(
            editorExecutable: "/opt/homebrew/bin/nvim",
            editorName: "nvim",
            target: target,
            readOnly: true
        )
        #expect(readOnlyArgv == [
            "/opt/homebrew/bin/nvim",
            "-R",
            "+call cursor(42,7)",
            "--",
            "/tmp/my dir/-weird'file$(rm).swift",
        ])
    }

    @Test func buildPopupArguments() {
        let target = OpenTarget(
            path: "/tmp/demo/keymaps.lua",
            line: 29,
            rawInput: "/tmp/demo/keymaps.lua:29"
        )
        let args = TmuxController.buildOpenPaneArguments(
            socketArgs: [],
            direction: .popup,
            splitSize: "",
            session: "9",
            clientName: "/dev/ttys004",
            activePane: nil,
            editorExecutable: "/opt/homebrew/bin/nvim",
            editorName: "nvim",
            target: target
        )
        #expect(args == [
            "display-popup", "-E",
            "-c", "/dev/ttys004",
            "-d", "/tmp/demo",
            "-w", "85%",
            "-h", "85%",
            "-T", " keymaps.lua ",
            "/opt/homebrew/bin/nvim",
            "+29",
            "--",
            "/tmp/demo/keymaps.lua",
        ])

        let customSize = TmuxController.buildOpenPaneArguments(
            socketArgs: [],
            direction: .popup,
            splitSize: "70%",
            session: "9",
            clientName: "/dev/ttys004",
            activePane: nil,
            editorExecutable: "/opt/homebrew/bin/nvim",
            editorName: "nvim",
            target: target
        )
        #expect(customSize.contains("70%"))
    }

    @Test func parseHyperlinksEnabled() {
        let disabled = """
        terminal-features[0] xterm*:clipboard:ccolour:cstyle:focus:title
        terminal-features[1] screen*:title
        """
        #expect(TmuxController.parseHyperlinksEnabled(disabled) == false)

        let enabled = """
        terminal-features[0] xterm*:clipboard:ccolour:cstyle:focus:title
        terminal-features[1] *:hyperlinks
        """
        #expect(TmuxController.parseHyperlinksEnabled(enabled) == true)
    }

    @Test func findDescendantNeovimPidAndAncestors() {
        let psOutput = """
          100    1 /Applications/Ghostty.app/Contents/MacOS/ghostty
          200  100 -zsh
          300  200 /opt/homebrew/bin/nvim
          301  300 /opt/homebrew/bin/nvim
        """
        let table = NeovimController.parseProcessTable(psOutput)
        let pane = TmuxPane(
            session: "9", windowIndex: "1", paneId: "%5", pid: 200,
            currentCommand: "nvim", isActive: false, isWindowActive: true,
            width: 100, height: 40, currentPath: "/tmp"
        )
        let pids = NeovimController.findNeovimPids(for: pane, processTable: table)
        #expect(pids == [300, 301])

        let ancestors = TerminalResolver.ancestorChain(startingAt: 300, processTable: table)
        #expect(ancestors == [300, 200, 100])
    }

    @Test func parseLsofUnixSockets() {
        let lsof = """
        p300
        f12
        n/var/folders/90/abc/T/nvim.user/xyz/nvim.300.0 type=STREAM
        f15
        n/tmp/custom-nvim.sock
        f16
        n/var/run/syslog
        """
        let sockets = NeovimController.parseLsofUnixSockets(lsof)
        #expect(sockets == [
            "/var/folders/90/abc/T/nvim.user/xyz/nvim.300.0",
            "/tmp/custom-nvim.sock",
        ])
    }
}
