#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="$ROOT/vendor/sing-box"
OUTPUT="$1"
TAG=v1.14.6
COMMIT=a713aee3058f97f3facc98e85244a3e73c82dca1
export GOTOOLCHAIN=go1.26.11

if [ ! -d "$SOURCE/.git" ]; then
    git clone --depth 1 --branch "$TAG" https://github.com/SagerNet/sing-box "$SOURCE"
fi
test "$(git -C "$SOURCE" rev-parse HEAD)" = "$COMMIT"
test -z "$(git -C "$SOURCE" status --porcelain)"

mkdir -p "$(dirname "$OUTPUT")"
cd "$SOURCE"
gomobile bind -target=android/arm64,android/amd64 -androidapi=26 \
    -javapkg=io.nekohasekai -libname=box -trimpath -buildvcs=false \
    -tags=with_gvisor,with_quic,with_grpc,with_utls,with_clash_api,with_naive_outbound,with_wireguard,badlinkname,tfogo_checklinkname0 \
    -ldflags="-s -w -checklinkname=0 -X github.com/sagernet/sing-box/constant.Version=$TAG" \
    -o "$OUTPUT" ./experimental/libbox
