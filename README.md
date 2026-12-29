# quickpop

[![CI](https://github.com/sudhamstarun/quickpop/actions/workflows/ci.yml/badge.svg)](https://github.com/sudhamstarun/quickpop/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Keep `Cmd+Click` in the terminal. A tiny native macOS handler that opens clicked `file://` links in your active `tmux` + Neovim pane instead of launching Xcode or TextEdit.

## Install

Requires macOS 13+, `tmux`, and `nvim` 0.7+. Zero runtime dependencies.

```bash
curl -fsSL https://raw.githubusercontent.com/sudhamstarun/quickpop/main/scripts/install.sh | bash
quickpop setup
```

`quickpop setup` enables OSC 8 hyperlinks in `~/.tmux.conf`, backs up your existing handlers to `~/.config/quickpop/backup-handlers.json`, and registers `QuickPop.app` for core text/code UTIs only (`plain-text`, `source-code`, `markdown`, `json`, `yaml`, `shell-script`).

## How It Works

- **Reuses Neovim** if a pane is already open in your active `tmux` client (`nvim --server --remote`).
- **Opens a floating popup** (`tmux display-popup`) otherwise. Press `:q` to close it.
- **Falls back safely** to your prior handler (or Zed / VS Code / TextEdit) when no `tmux` session is attached.
- **Zero overhead**: no Dock icon (`LSUIElement = true`), exits after 3 seconds idle.

## Config

Optional. Run `quickpop config init` to generate `~/.config/quickpop/config.toml`. Key defaults:

```toml
reuse_nvim = "window"       # "window" | "session" | "never"
split_direction = "popup"   # "popup" | "horizontal" | "vertical" | "auto" | "window"
editor = "nvim"             # "nvim" | "vim" | "hx" | path
read_only = false
focus_terminal = true
fallback_app = "auto"       # "auto" | bundle ID | "none"
debug_log = false
```

## Line Numbers

LaunchServices strips `#L42` fragments from standard `file://` clicks, though the file still opens in your pane. For exact line/column jumps, use `quickpop://` or the CLI:

```bash
open "quickpop:///path/to/file.swift#L42"
quickpop open src/main.swift:42:5
```

## Commands

| Command | Description |
| :--- | :--- |
| `quickpop setup` | Guided setup (tmux hyperlinks, handlers, doctor, test link) |
| `quickpop install [--full] [--ext <.ext>]` | Register `QuickPop.app` and back up prior handlers |
| `quickpop uninstall` | Restore backed-up macOS handlers |
| `quickpop status` | Show current handlers and active tmux/Neovim target |
| `quickpop doctor` | Check app, `tmux`, hyperlinks, `nvim`, and fallback |
| `quickpop open <file-or-url>...` | Route file(s) from the CLI |
| `quickpop config [path\|show\|init]` | View or create config |
| `quickpop logs` | View recent log lines |

## Uninstall

```bash
quickpop uninstall
rm -rf /Applications/QuickPop.app /usr/local/bin/quickpop ~/.local/bin/quickpop
```

## License

MIT — see [LICENSE](LICENSE).
