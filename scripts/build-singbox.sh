#!/bin/bash
# Build sing-box CLI (macOS arm64) — исполняемый файл, который privileged
# helper запускает от root (TUN/utun создаётся самим sing-box, auto_route).
# Заменяет Libbox.xcframework: NetworkExtension больше не используется.
# Output: macos/Frameworks/sing-box
set -euo pipefail

SINGBOX_VERSION="${SINGBOX_VERSION:-v1.14.6}"
SINGBOX_COMMIT="${SINGBOX_COMMIT:-a713aee3058f97f3facc98e85244a3e73c82dca1}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/vendor/sing-box"
OUT="$ROOT/macos/Frameworks"

export PATH="$HOME/go/bin:/opt/homebrew/bin:$PATH"

if [ ! -d "$SRC/.git" ]; then
    echo "==> cloning sing-box $SINGBOX_VERSION"
    git clone --depth 1 --branch "$SINGBOX_VERSION" https://github.com/SagerNet/sing-box "$SRC"
fi

ACTUAL_COMMIT="$(git -C "$SRC" rev-parse HEAD)"
if [ "$ACTUAL_COMMIT" != "$SINGBOX_COMMIT" ]; then
    echo "sing-box source mismatch: expected $SINGBOX_COMMIT, got $ACTUAL_COMMIT" >&2
    exit 1
fi
if [ -n "$(git -C "$SRC" status --porcelain --untracked-files=all)" ]; then
    echo "sing-box source tree is modified; refusing to build an untracked dependency set" >&2
    exit 1
fi

echo "==> go build sing-box CLI (darwin/arm64)"
cd "$SRC"
mkdir -p "$OUT"
# Naive outbound на Apple-платформах использует Cronet и требует CGO/Xcode.
# Явно сохраняем общий с приложением deployment target macOS 14.
CGO_ENABLED=1 GOOS=darwin GOARCH=arm64 \
    CGO_CFLAGS="-mmacosx-version-min=14.0" \
    CGO_LDFLAGS="-mmacosx-version-min=14.0" \
    go build \
    -tags with_gvisor,with_quic,with_grpc,with_utls,with_clash_api,with_naive_outbound,with_wireguard \
    -trimpath \
    -ldflags "-X github.com/sagernet/sing-box/constant.Version=${SINGBOX_VERSION} -s -w -buildid=" \
    -o "$OUT/sing-box" \
    ./cmd/sing-box

echo "==> done: $OUT/sing-box"
