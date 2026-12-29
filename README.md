# paneopen

[![CI](https://github.com/sudhamstarun/paneopen/actions/workflows/ci.yml/badge.svg)](https://github.com/sudhamstarun/paneopen/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**Click a `file://` link in any macOS terminal, open it right inside your active `tmux` + Neovim pane.**

<!-- TODO: Drop a 5-second screen recording at docs/demo.gif and uncomment:
![paneopen demo](docs/demo.gif)
-->

---

## The Problem

If you live in **Ghostty (or Alacritty / Kitty / WezTerm / iTerm2) + `tmux` + Neovim** and use terminal AI coding CLIs (**Claude Code, OpenCode, Codex, Pi, Antigravity**), you've hit this daily annoyance:

1. Your AI agent outputs clickable `file://` links to files it just edited or found.
2. You `Cmd+Click` a file to inspect it.
3. Because macOS terminals like Ghostty and Alacritty hand `file://` links straight to macOS LaunchServices, **macOS yanks you out of your terminal** and cold-boots Xcode, TextEdit, TeXShop, or Zed in a separate window.
4. Meanwhile, your Neovim is already sitting in the `tmux` pane right next to the agent.

**`paneopen` fixes that one paper cut.** It is a tiny, zero-Dock-icon (`LSUIElement = true`) native Swift `.app` bundle + CLI with zero external runtime dependencies—no Electron, no Python, no `nvr`, no `duti` needed.

---

## How It Works

```text
Cmd+Click file:// link in any macOS terminal (Ghostty, Alacritty, Kitty, WezTerm, iTerm2, etc.)
   │
   ▼
PaneOpen.app (native Swift, LSUIElement = true, exits after 3s idle)
   ├── Attached tmux client found? (picks most recently active client)
   │      ├── Existing nvim pane? ──▶ native `nvim --server <socket> --remote` + `select-pane`
   │      └── No nvim pane?       ──▶ `tmux split-window -- nvim <file>` (`:q` closes the split)
   │      └── Re-focuses the owning terminal via `client_pid` process ancestry
   └── No tmux session attached?  ──▶ Loop-safe fallback (prior UTI handler / Zed / VS Code / TextEdit)
```

- **Smart Neovim reuse**: Walks the process tree of your tmux panes, discovers Neovim's Unix RPC socket automatically (`$TMPDIR/nvim.$USER` + `lsof` fallback for custom `--listen` paths), and opens the file via Neovim's built-in `--server --remote` API.
- **Zero-clutter splits**: If no Neovim pane is open, `paneopen` opens a clean `tmux` split (`split-window -h` by default, or read-only peek mode with `read_only = true`). Press `:q` and you're right back in your AI CLI.
- **Doesn't hijack your Mac**: Only registers 6 core text/code UTIs (`public.plain-text`, `public.source-code`, `net.daringfireball.markdown`, `public.json`, `public.yaml`, `public.shell-script`). PDFs, images, `.html`, and folders stay untouched.
- **Zero idle overhead**: Launches on click with no Dock icon, routes the file in milliseconds, and terminates cleanly after 3 seconds of idle time.

---

## Install (2 Commands)

Requires **macOS 13+** (Apple Silicon or Intel), `tmux`, and `nvim` (0.7+). Zero external runtime dependencies (`duti` / `nvr` not required).

```bash
# 1. Download & verify the 692 KB universal macOS release into /Applications/PaneOpen.app (~2s)
curl -fsSL https://raw.githubusercontent.com/sudhamstarun/paneopen/main/scripts/install.sh | bash

# 2. Guided setup: enables tmux OSC 8 hyperlinks, backs up prior handlers, registers core UTIs
paneopen setup
```

<details>
<summary>Alternative: Homebrew Cask</summary>

```bash
brew trust sudhamstarun/tap
brew install --cask --no-quarantine sudhamstarun/tap/paneopen
paneopen setup
```

</details>

<details>
<summary>Alternative: Build from source</summary>

Requires Apple Command Line Tools (`swift`).

```bash
git clone https://github.com/sudhamstarun/paneopen.git
cd paneopen
make install
paneopen setup
```

</details>

> **What happens during `paneopen setup`?**
> 1. Offers to add `set -as terminal-features ",*:hyperlinks"` to `~/.tmux.conf` (and apply it live) so `tmux` stops stripping OSC 8 hyperlinks.
> 2. Snapshots your existing macOS `editor` handlers to `~/.config/paneopen/backup-handlers.json`.
> 3. Registers `PaneOpen.app` natively via macOS CoreServices (`editor` role) for the 6 core text/code UTIs. macOS may prompt you to confirm each default-app change.
> 4. Runs `paneopen doctor` and prints a clickable test link right in your terminal.

---

## Who This Is For (and Not For)

- **Great fit**: Terminal-first developers using Ghostty / Alacritty / Kitty / WezTerm / iTerm2 + `tmux` + Neovim (or Vim / Helix) alongside AI coding CLIs.
- **Not needed**: If your primary editor is Zed, VS Code, or Cursor—macOS opening clicked links in Zed/VS Code is already the behavior you want.

---

## Configuration (Optional)

Generate a commented config at `~/.config/paneopen/config.toml`:

```bash
paneopen config init
```

```toml
# Where to look for an existing Neovim pane before opening a new split:
#   "window" (default) | "session" | "never"
reuse_nvim = "window"

# Split layout when no Neovim pane is reused:
#   "horizontal" (default) | "vertical" | "auto" | "window"
split_direction = "horizontal"

# Optional tmux split size (e.g. "50%", "40%"). Empty = tmux default.
split_size = ""

# Terminal editor for new splits ("nvim", "vim", "hx", or full path)
editor = "nvim"

# Peek mode: open transient splits read-only (passes -R to nvim/vim)
read_only = false

# Re-focus the owning terminal window (auto-detected from tmux client_pid)
focus_terminal = true
terminal_app = ""

# Fallback when no tmux session is attached:
#   "auto" (backed-up prior handler -> Zed / VS Code / TextEdit), bundle ID, or "none"
fallback_app = "auto"

# Log AppleEvent & routing details to ~/Library/Logs/paneopen.log
debug_log = false
```

---

## FAQ

<details>
<summary><strong>What about line numbers like <code>file:///path/foo.swift#L42</code>?</strong></summary>

`paneopen` parses `#L123`, `#L123-L145`, `#L123C5`, `?line=123&col=5`, and `:123:5`.

**macOS LaunchServices caveat:** When a terminal passes a standard `file:///path/foo.swift#L42` URL to macOS (`odoc`), LaunchServices strips the `#L42` fragment before delivering it to *any* app. The file will still open cleanly in your tmux/Neovim pane.

For tools, terminals, or scripts that support custom URL schemes, `paneopen` also registers **`paneopen://`** (delivered via `GURL`, where `#L` fragments and `?line=&col=` parameters are preserved 100% intact):

```bash
open "paneopen:///path/to/file.swift#L42-L60"
open "paneopen://open?path=/path/to/file.swift&line=42&col=5"
paneopen open src/main.swift:42:5
```

</details>

<details>
<summary><strong>Does it hijack PDFs, images, or <code>.html</code> files?</strong></summary>

No. `paneopen setup` only registers 6 core text/code UTIs (`public.plain-text`, `public.source-code`, `net.daringfireball.markdown`, `public.json`, `public.yaml`, `public.shell-script`). PDFs, images, media, `.html`, and folders remain untouched. You can register additional types anytime with `paneopen install --ext .rs` or `paneopen install --full`.

</details>

<details>
<summary><strong>Does it stay running in the background or appear in the Dock?</strong></summary>

No. `PaneOpen.app` sets `LSUIElement = true` (zero Dock icon, zero Cmd+Tab entry) and exits automatically 3 seconds after handling the last click.

</details>

<details>
<summary><strong>Why did links stop being clickable inside <code>tmux</code>?</strong></summary>

`tmux` strips OSC 8 hyperlinks by default. Make sure `~/.tmux.conf` has:

```tmux
set -as terminal-features ",*:hyperlinks"
```

Then restart your `tmux` server (or run `tmux set -as terminal-features ",*:hyperlinks"` and reattach). Run `paneopen doctor` to verify.

</details>

---

## CLI Reference

| Command | Description |
| :--- | :--- |
| `paneopen setup [--yes] [--no-tmux] [--full]` | Guided setup (tmux hyperlinks + file handlers + doctor + test link) |
| `paneopen install [--dry-run] [--full] [--uti <uti>] [--ext <.ext>]` | Snapshot current `editor` handlers & register `PaneOpen.app` |
| `paneopen uninstall [--dry-run]` | Restore every backed-up macOS handler cleanly |
| `paneopen status` | Show current UTI handlers and active tmux/Neovim target |
| `paneopen doctor` | Verify `PaneOpen.app`, `tmux`, hyperlinks, `nvim`, and fallback app |
| `paneopen open [--dry-run] <file-or-url>...` | Route file(s) directly from the command line |
| `paneopen config [path\|show\|init]` | View or initialize `~/.config/paneopen/config.toml` |
| `paneopen logs [--lines N]` | Inspect recent lines of `~/Library/Logs/paneopen.log` |

---

## Clean Uninstall

```bash
paneopen uninstall    # restores every original macOS handler from backup
rm -rf /Applications/PaneOpen.app /usr/local/bin/paneopen ~/.local/bin/paneopen
# (or `brew uninstall --cask paneopen` if installed via Homebrew)
```

## License

MIT — see [LICENSE](LICENSE).
