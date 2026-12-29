#!/usr/bin/env bash
set -euo pipefail

REPO="${PANEOPEN_REPO:-sudhamstarun/paneopen}"
REPO_URL="https://github.com/${REPO}.git"
REF="${PANEOPEN_REF:-main}"
APP_INSTALL_DIR="${APP_DIR:-/Applications}"
BIN_INSTALL_DIR="${BIN_DIR:-}"
FROM_SOURCE="${PANEOPEN_FROM_SOURCE:-0}"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "error: paneopen is a macOS utility." >&2
    exit 1
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/paneopen-install.XXXXXX")"
cleanup() {
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

install_bundle() {
    local app_src="$1"
    local target_app="$APP_INSTALL_DIR/PaneOpen.app"

    echo "==> Installing app to $target_app..."
    mkdir -p "$APP_INSTALL_DIR"
    rm -rf "$target_app"
    ditto "$app_src" "$target_app"

    xattr -dr com.apple.quarantine "$target_app" 2>/dev/null || true

    local lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    if [[ -x "$lsregister" ]]; then
        echo "==> Registering with LaunchServices..."
        "$lsregister" -f "$target_app"
    fi

    if [[ -z "$BIN_INSTALL_DIR" ]]; then
        if [[ -d "/usr/local/bin" && -w "/usr/local/bin" ]]; then
            BIN_INSTALL_DIR="/usr/local/bin"
        elif [[ -d "/opt/homebrew/bin" && -w "/opt/homebrew/bin" ]]; then
            BIN_INSTALL_DIR="/opt/homebrew/bin"
        else
            BIN_INSTALL_DIR="$HOME/.local/bin"
        fi
    fi

    mkdir -p "$BIN_INSTALL_DIR"
    ln -sf "$target_app/Contents/MacOS/paneopen" "$BIN_INSTALL_DIR/paneopen"
    echo "==> Installed CLI symlink: $BIN_INSTALL_DIR/paneopen"
}

try_prebuilt_release() {
    local release_json
    release_json="$(curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest" 2>/dev/null || true)"
    [[ -n "$release_json" ]] || return 1

    local zip_url
    zip_url="$(printf '%s' "$release_json" | grep -oE 'https://github\.com/[^"]+PaneOpen-[^"]+-macos\.zip' | head -n 1 || true)"
    [[ -n "$zip_url" ]] || return 1

    local checksums_url
    checksums_url="$(printf '%s' "$release_json" | grep -oE 'https://github\.com/[^"]+checksums\.txt' | head -n 1 || true)"

    local zip_name
    zip_name="$(basename "$zip_url")"
    echo "==> Downloading prebuilt release ($zip_name)..."
    curl -fsSL "$zip_url" -o "$TMP_DIR/$zip_name"

    if [[ -n "$checksums_url" ]]; then
        curl -fsSL "$checksums_url" -o "$TMP_DIR/checksums.txt"
        echo "==> Verifying SHA256 checksum..."
        (cd "$TMP_DIR" && shasum -a 256 -c checksums.txt)
    fi

    echo "==> Extracting PaneOpen.app..."
    ditto -x -k "$TMP_DIR/$zip_name" "$TMP_DIR/extracted"
    [[ -d "$TMP_DIR/extracted/PaneOpen.app" ]] || return 1

    install_bundle "$TMP_DIR/extracted/PaneOpen.app"
    return 0
}

if [[ "$FROM_SOURCE" != "1" ]] && try_prebuilt_release; then
    echo ""
    echo "Done! Next step: run 'paneopen setup' to enable tmux hyperlinks and register file handlers."
else
    if ! command -v swift >/dev/null 2>&1; then
        echo "error: Swift toolchain not found. Install Apple Command Line Tools first:" >&2
        echo "       xcode-select --install" >&2
        exit 1
    fi
    if ! command -v git >/dev/null 2>&1; then
        echo "error: git not found." >&2
        exit 1
    fi

    echo "==> Building paneopen from source ($REF)..."
    git clone --depth 1 --branch "$REF" "$REPO_URL" "$TMP_DIR/paneopen" >/dev/null 2>&1
    chmod +x "$TMP_DIR/paneopen/scripts/build-app.sh"
    "$TMP_DIR/paneopen/scripts/build-app.sh" install
fi

if ! command -v paneopen >/dev/null 2>&1; then
    echo ""
    echo "Note: add $BIN_INSTALL_DIR to your PATH if 'paneopen' is not found in your shell."
fi
