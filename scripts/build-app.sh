#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/QuickPop.app"
APP_INSTALL_DIR="${APP_DIR:-/Applications}"
BIN_INSTALL_DIR="${BIN_DIR:-}"
MODE="${1:-build}"
VERSION="${2:-}"
UNIVERSAL="${UNIVERSAL:-0}"

cd "$ROOT_DIR"

if [[ "$UNIVERSAL" == "1" || "$MODE" == "release" ]]; then
    echo "==> Building universal release binaries (arm64 + x86_64 via lipo)..."
    swift build -c release --triple arm64-apple-macosx13.0
    swift build -c release --triple x86_64-apple-macosx13.0

    ARM_BIN="$(swift build -c release --triple arm64-apple-macosx13.0 --show-bin-path)"
    X86_BIN="$(swift build -c release --triple x86_64-apple-macosx13.0 --show-bin-path)"

    echo "==> Assembling universal $APP_BUNDLE..."
    rm -rf "$APP_BUNDLE"
    mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
    lipo -create "$ARM_BIN/QuickPopApp" "$X86_BIN/QuickPopApp" -output "$APP_BUNDLE/Contents/MacOS/QuickPopApp"
    lipo -create "$ARM_BIN/quickpop" "$X86_BIN/quickpop" -output "$APP_BUNDLE/Contents/MacOS/quickpop"
else
    echo "==> Building release binaries (swift build -c release)..."
    swift build -c release
    BIN_PATH="$(swift build -c release --show-bin-path)"
    APP_EXEC="$BIN_PATH/QuickPopApp"
    CLI_EXEC="$BIN_PATH/quickpop"

    if [[ ! -x "$APP_EXEC" || ! -x "$CLI_EXEC" ]]; then
        echo "error: expected binaries not found in $BIN_PATH" >&2
        exit 1
    fi

    echo "==> Assembling $APP_BUNDLE..."
    rm -rf "$APP_BUNDLE"
    mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
    cp "$APP_EXEC" "$APP_BUNDLE/Contents/MacOS/QuickPopApp"
    cp "$CLI_EXEC" "$APP_BUNDLE/Contents/MacOS/quickpop"
fi

cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
printf "APPL????" > "$APP_BUNDLE/Contents/PkgInfo"

if [[ -n "$VERSION" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP_BUNDLE/Contents/Info.plist"
fi

echo "==> Ad-hoc codesigning $APP_BUNDLE..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

if [[ "$MODE" == "release" ]]; then
    if [[ -z "$VERSION" ]]; then
        VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_BUNDLE/Contents/Info.plist")"
    fi
    ZIP_NAME="QuickPop-${VERSION}-macos.zip"
    ZIP_PATH="$BUILD_DIR/$ZIP_NAME"
    rm -f "$ZIP_PATH" "$BUILD_DIR/checksums.txt"

    echo "==> Packaging $ZIP_PATH..."
    ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_PATH"
    (cd "$BUILD_DIR" && shasum -a 256 "$ZIP_NAME" > checksums.txt)

    echo "==> Binary architectures:"
    lipo -info "$APP_BUNDLE/Contents/MacOS/QuickPopApp"
    lipo -info "$APP_BUNDLE/Contents/MacOS/quickpop"
    echo "==> Checksum:"
    cat "$BUILD_DIR/checksums.txt"
elif [[ "$MODE" == "install" ]]; then
    TARGET_APP="$APP_INSTALL_DIR/QuickPop.app"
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
    ln -sf "$TARGET_APP/Contents/MacOS/quickpop" "$BIN_INSTALL_DIR/quickpop"
    echo "==> Installed CLI symlink: $BIN_INSTALL_DIR/quickpop"
    echo ""
    echo "Done! Next step: run 'quickpop setup' to enable tmux hyperlinks and register file handlers."
else
    echo "==> Built $APP_BUNDLE"
fi
