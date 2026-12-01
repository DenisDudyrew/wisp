#!/bin/bash
# Build sing-box CLI (macOS arm64) — исполняемый файл, который privileged
# helper запускает от root (TUN/utun создаётся самим sing-box, auto_route).
# Заменяет Libbox.xcframework: NetworkExtension больше не используется.
# Output: macos/Frameworks/sing-box
set -euo pipefail

SINGBOX_VERSION="${SINGBOX_VERSION:-v1.14.6}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/vendor/sing-box"
OUT="$ROOT/macos/Frameworks"

export PATH="$HOME/go/bin:/opt/homebrew/bin:$PATH"

if [ ! -d "$SRC/.git" ]; then
    echo "==> cloning sing-box $SINGBOX_VERSION"
    git clone --depth 1 --branch "$SINGBOX_VERSION" https://github.com/SagerNet/sing-box "$SRC"
fi

echo "==> go build sing-box CLI (darwin/arm64)"
cd "$SRC"
mkdir -p "$OUT"
CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build \
    -tags with_gvisor,with_quic,with_grpc,with_utls,with_reality_server,with_clash_api,with_ech \
    -trimpath -ldflags "-s -w" \
    -o "$OUT/sing-box" \
    ./cmd/sing-box

echo "==> done: $OUT/sing-box"
