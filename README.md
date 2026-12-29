# paneopen

[![CI](https://github.com/sudhamstarun/paneopen/actions/workflows/ci.yml/badge.svg)](https://github.com/sudhamstarun/paneopen/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**Click a `file://` link in Ghostty, open it in your active `tmux` + Neovim pane.**

Stop macOS from yanking you out of your terminal into Xcode, TextEdit, or Zed every time you `Cmd+Click` a file link from Claude Code, OpenCode, Codex, Pi, or Antigravity.

<!-- TODO: Add a 6-second demo GIF here: ![paneopen demo](docs/demo.gif) -->

```text
Cmd+Click file:// link in Ghostty (tmux + AI CLI)
   │
   ▼
PaneOpen.app (native Swift, LSUIElement = true, zero Dock icon)
   ├── Active tmux client found?
   │      ├── Existing nvim pane? ──▶ nvim --server <socket> --remote <file> + select-pane
   │      └── No nvim pane?       ──▶ tmux split-window -- nvim <file>  (:q closes split)
   └── No tmux attached?          ──▶ Loop-safe fallback (Zed / VS Code / prior handler)
```

## Why?

If you live in **Ghostty (or Alacritty / Kitty / WezTerm / iTerm2) + `tmux` + Neovim**, clicking a file link from an AI coding CLI on macOS breaks your flow: Ghostty delegates `file://` links directly to macOS LaunchServices, which cold-boots a separate GUI app.

`paneopen` is a tiny, zero-Dock-icon (`LSUIElement = true`) native Swift `.app` bundle + CLI that catches those clicks and routes them right back into your terminal:

- **Reuses your running Neovim pane** via native `nvim --server` RPC (zero `nvr` / Python dependency)
- **Or opens a clean `tmux` split** (`nvim` closes right back to your AI CLI on `:q`)
- **Targets your most recently active attached `tmux` client** and re-focuses its terminal window automatically
- **Falls back cleanly** to your previous GUI editor (Zed, VS Code, TextEdit, etc.) when no `tmux` session is attached — never loops
- **One-command clean uninstall** that snapshots and restores your previous macOS handlers

---

## 3-Step Install

Requires macOS 13+, Apple Command Line Tools (`swift`), `tmux`, `nvim` (0.7+), and [`duti`](https://github.com/moretension/duti).

```bash
# 1. Install duti
brew install duti

# 2. Build, ad-hoc sign, and install /Applications/PaneOpen.app + CLI
git clone https://github.com/sudhamstarun/paneopen.git
cd paneopen && make install

# 3. Enable OSC 8 hyperlinks in tmux (~/.tmux.conf) & register handlers
echo 'set -as terminal-features ",*:hyperlinks"' >> ~/.tmux.conf
tmux set -as terminal-features ",*:hyperlinks"   # or restart tmux server
paneopen install
```

> **Important (`tmux` hyperlinks):** `tmux` strips OSC 8 hyperlinks by default. Without `set -as terminal-features ",*:hyperlinks"` in `~/.tmux.conf` (and restarting your `tmux` server or applying it live), `Cmd+Click` links from AI CLIs inside `tmux` will never reach `paneopen`. `paneopen doctor` checks this automatically.

> **Note on macOS prompts:** Modern macOS uses the `editor` role (`duti -s ... editor`) rather than `all` and prompts you to confirm each default-app change. `paneopen install` registers a compact 6-UTI core set (`public.plain-text`, `public.source-code`, `net.daringfireball.markdown`, `public.json`, `public.yaml`, `public.shell-script`) so you aren't spammed with 40+ dialogs. Use `paneopen install --uti <uti>` / `--ext <.ext>` (or `--full`) to add more.

Run `paneopen doctor` anytime to verify your setup:

```bash
paneopen doctor
```

---

## Configuration (Optional)

Initialize `~/.config/paneopen/config.toml` with:

```bash
paneopen config init
```

Key options:

```toml
# "window" (default) | "session" | "never"
reuse_nvim = "window"

# "horizontal" (default) | "vertical" | "auto" | "window"
split_direction = "horizontal"

# "nvim" (default), "vim", "hx", or full binary path
editor = "nvim"

# Optional peek mode: open transient splits read-only (nvim -R), closes cleanly on :q
read_only = false

# Auto-detect terminal from tmux client process ancestry when empty
focus_terminal = true
terminal_app = ""

# "auto" (prior UTI handler -> Zed/VS Code/TextEdit), explicit bundle ID, or "none"
fallback_app = "auto"

# Log detailed AppleEvent & routing diagnostics to ~/Library/Logs/paneopen.log
debug_log = false
```

---

## Line Numbers (`#L123`) & `paneopen://` URLs

`paneopen` parses `#L123`, `#L123-L145`, `#L123C5`, `?line=123&col=5`, and `:123:5` references.

**Important macOS LaunchServices caveat:** When a terminal hands a standard `file:///path/to/file.swift#L42` URL to macOS LaunchServices (`odoc`), macOS strips the `#L42` fragment before delivering the file to *any* handler app. The file will still open cleanly in your tmux/Neovim pane.

For tools, terminals, or scripts that support custom URL schemes or CLI hooks, `paneopen` also registers the **`paneopen://`** scheme (delivered via `GURL`, where fragments and query parameters are preserved 100% intact):

```bash
open "paneopen:///path/to/file.swift#L42-L60"
open "paneopen://open?path=/path/to/file.swift&line=42&col=5"
paneopen open src/main.swift:42:5
```

---

## CLI Reference

| Command | Description |
| :--- | :--- |
| `paneopen install [--dry-run] [--full] [--uti <uti>]` | Snapshot current `editor` handlers & register `PaneOpen.app` |
| `paneopen uninstall [--dry-run]` | Restore previously backed-up macOS handlers |
| `paneopen status` | Show current UTI handlers and active tmux/Neovim target |
| `paneopen doctor` | Verify `PaneOpen.app`, `duti`, `tmux`, `nvim`, and fallback app |
| `paneopen open [--dry-run] <file-or-url>...` | Open file(s) directly via the router |
| `paneopen config [path\|show\|init]` | View or generate `~/.config/paneopen/config.toml` |
| `paneopen logs [--lines N]` | Inspect recent lines of `~/Library/Logs/paneopen.log` |

---

## Clean Uninstall

```bash
paneopen uninstall   # restores all backed-up UTI handlers
make uninstall       # removes /Applications/PaneOpen.app and CLI symlink
```

## License

MIT — see [LICENSE](LICENSE).
