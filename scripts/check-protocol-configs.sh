#!/bin/bash
# Проверяет сгенерированные production-конфиги реальным sing-box parser.
# Сетевые подключения не выполняются; все ключи и серверы — тестовые.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/wisp-protocol-check.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

cargo build --manifest-path core/Cargo.toml --locked --example dump_config
GENERATOR="core/target/debug/examples/dump_config"
SING_BOX="macos/Frameworks/sing-box"

WG_URI='wireguard://YNXtAzepDqRv9H52osJVDQnznT5AM11eCK3ESpwSt04%3D@engage.cloudflareclient.com:2408?publickey=Z1XXLsKYkYxuiYjJIkRvtIKFepCYHTgON%2BGwPq7SOV4%3D&address=172.16.0.2%2F32&mtu=1280#WARP'
URIS=(
  'vless://7c9e6679-7425-40de-944b-e07fc1f90ae7@example.com:443?security=tls&flow=xtls-rprx-vision&sni=example.com&fp=firefox&alpn=h2,http/1.1&type=tcp&allowInsecure=1#vless-vision'
  'trojan://pass@example.com:443#trojan'
  'hysteria2://pass@example.com:443?sni=example.com#hy2'
  'tuic://ca7788f8-1a37-4a38-a9c4-51dc08f7f0a8:pass@example.com:443?sni=example.com#tuic'
  'socks5h://user:pass@127.0.0.1:1080#socks'
  'http://user:pass@127.0.0.1:8080#http'
  'https://user:pass@example.com:443?sni=example.com#https'
  'anytls://pass@example.com:443?sni=example.com#anytls'
  'naive+https://user:pass@example.com:443#naive'
  'naive+quic://user:pass@example.com:443#naive-quic'
  "$WG_URI"
)

for uri in "${URIS[@]}"; do
  scheme="${uri%%://*}"
  "$GENERATOR" <<< "$uri" > "$TMP/config.json"
  "$SING_BOX" check -c "$TMP/config.json"
  echo "sing-box config OK: $scheme"
done

printf '%s\n%s\n%s\n' \
  'socks5h://user:pass@127.0.0.1:1080#socks' \
  'http://user:pass@127.0.0.1:8080#http' \
  "$WG_URI" | "$GENERATOR" --smart > "$TMP/smart.json"
"$SING_BOX" check -c "$TMP/smart.json"
echo 'sing-box config OK: mixed smart + WireGuard endpoint'

cargo test --manifest-path core/Cargo.toml --locked --test structured check_structured_with_sing_box -- --ignored
