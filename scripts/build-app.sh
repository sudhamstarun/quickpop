#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/PaneOpen.app"
APP_INSTALL_DIR="${APP_DIR:-/Applications}"
BIN_INSTALL_DIR="${BIN_DIR:-}"
INSTALL_MODE="${1:-build}"

echo "==> Building release binaries (swift build -c release)..."
cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)"
APP_EXEC="$BIN_PATH/PaneOpenApp"
CLI_EXEC="$BIN_PATH/paneopen"

if [[ ! -x "$APP_EXEC" || ! -x "$CLI_EXEC" ]]; then
    echo "error: expected binaries not found in $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$APP_EXEC" "$APP_BUNDLE/Contents/MacOS/PaneOpenApp"
cp "$CLI_EXEC" "$APP_BUNDLE/Contents/MacOS/paneopen"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
printf "APPL????" > "$APP_BUNDLE/Contents/PkgInfo"

echo "==> Ad-hoc codesigning $APP_BUNDLE..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

if [[ "$INSTALL_MODE" == "install" ]]; then
    TARGET_APP="$APP_INSTALL_DIR/PaneOpen.app"
    echo "==> Installing app to $TARGET_APP..."
    mkdir -p "$APP_INSTALL_DIR"
    rm -rf "$TARGET_APP"
    cp -R "$APP_BUNDLE" "$TARGET_APP"

    LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    if [[ -x "$LSREGISTER" ]]; then
        echo "==> Registering with LaunchServices..."
        "$LSREGISTER" -f "$TARGET_APP"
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
    ln -sf "$TARGET_APP/Contents/MacOS/paneopen" "$BIN_INSTALL_DIR/paneopen"
    echo "==> Installed CLI symlink: $BIN_INSTALL_DIR/paneopen"
    echo ""
    echo "Done! Next step: run 'paneopen setup' to enable tmux hyperlinks and register file handlers."
else
    echo "==> Built $APP_BUNDLE"
fi
