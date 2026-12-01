#!/bin/bash
# Build Libbox.xcframework (sing-box core) for macOS arm64 via gomobile.
# Output: vendor/libbox/Libbox.xcframework
#
# LEGACY: macOS-клиент больше не использует libbox — после отказа от
# NetworkExtension туннель поднимает sing-box CLI через privileged helper
# (см. scripts/build-singbox.sh). Скрипт оставлен как основа для Android
# gomobile-сборки (.aar).
set -euo pipefail

SINGBOX_VERSION="${SINGBOX_VERSION:-v1.14.6}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/vendor"
SRC="$WORK/sing-box"
OUT="$ROOT/macos/Frameworks"

export PATH="$HOME/go/bin:/opt/homebrew/bin:$PATH"
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}"

if [ ! -d "$SRC/.git" ]; then
    echo "==> cloning sing-box $SINGBOX_VERSION"
    git clone --depth 1 --branch "$SINGBOX_VERSION" https://github.com/SagerNet/sing-box "$SRC"
fi

if ! command -v gomobile >/dev/null; then
    echo "==> installing gomobile"
    go install golang.org/x/mobile/cmd/gomobile@latest
fi

if ! command -v gobind >/dev/null; then
    echo "==> gomobile init (build gobind)"
    gomobile init
fi

echo "==> gomobile bind (macos/arm64)"
cd "$SRC"
# gomobile (Go 1.24+) требует tool-запись gobind в go.mod модуля
go get -tool golang.org/x/mobile/cmd/gobind@latest
go mod download
mkdir -p "$OUT"
gomobile bind -v \
    -target=macos/arm64 \
    -o "$OUT/Libbox.xcframework" \
    -ldflags="-s -w" -trimpath \
    ./experimental/libbox

echo "==> done: $OUT/Libbox.xcframework"
