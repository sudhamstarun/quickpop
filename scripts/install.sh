#!/usr/bin/env bash
set -euo pipefail

REPO_URL="${PANEOPEN_REPO_URL:-https://github.com/sudhamstarun/paneopen.git}"
REF="${PANEOPEN_REF:-main}"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "error: paneopen is a macOS utility." >&2
    exit 1
fi

if ! command -v swift >/dev/null 2>&1; then
    echo "error: Swift toolchain not found. Install Apple Command Line Tools first:" >&2
    echo "       xcode-select --install" >&2
    exit 1
fi

if ! command -v git >/dev/null 2>&1; then
    echo "error: git not found." >&2
    exit 1
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/paneopen-install.XXXXXX")"
cleanup() {
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

echo "==> Downloading paneopen ($REF)..."
git clone --depth 1 --branch "$REF" "$REPO_URL" "$TMP_DIR/paneopen" >/dev/null 2>&1

chmod +x "$TMP_DIR/paneopen/scripts/build-app.sh"
"$TMP_DIR/paneopen/scripts/build-app.sh" install

if ! command -v paneopen >/dev/null 2>&1; then
    echo ""
    echo "Note: add ~/.local/bin to your PATH if 'paneopen' is not found in your shell."
fi
